import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' hide Screen;

import '../../l10n/generated/app_localizations.dart';
import '../model/act.dart';
import '../model/media.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'engine.dart';
import 'frame_rate.dart';
import 'picture.dart';
import 'subtitles.dart';
import 'web_files.dart';

/// The browser's own player, with new frames on a canvas over it. It takes the commands and properties of mpv that the app uses, and keeps those values itself where
/// the video element has no such thing.
class WebPlayer implements Player {
  final Picture _picture;
  final WebFiles _files;
  WebPlayer(this._picture, this._files);

  HTMLVideoElement get _video => _picture.video;

  @override
  final acts = Act.values.toSet().difference({
    // An iPhone gives it to a <video> alone, without what lies over it. There the film has the whole page anyway
    if (!document.getProperty('fullscreenEnabled'.toJS).isTruthy.toDart) Act.fullScreen, // there it is not even false
    Act.previousChapter,
    Act.nextChapter,
    Act.soundTrack,
    Act.soundEarlier,
    Act.soundLater,
    Act.screenshot,
    Act.screenshotFilm,
    Act.smallWindow,
    Act.onTop,
    Act.showFile,
  });
  @override
  final settings = Setting.values.toSet().difference(const {
    Setting.soundTrack,
    Setting.soundDelay,
    Setting.loudest,
    Setting.crop,
    Setting.rotation,
  });

  /// By the names of mpv.
  final Map<String, Object?> _values = {'volume': 100.0, 'sub-scale': 1.0, 'sub-pos': 100.0, 'speed': 1.0};

  /// What belongs to one film.
  static const _own = ['sub-delay', 'video-aspect-override', 'panscan', 'ab-loop-a', 'ab-loop-b', 'sid'];

  final _position = ValueNotifier(Duration.zero);
  @override
  ValueListenable<Duration> get position => _position;

  StreamController<PlayerStatus>? _reports;
  late L10n _texts;
  Timer? _clock;
  int _ticks = 0;

  @override
  Future<Stream<PlayerStatus>> start(int picture, String language) async {
    final locale = Locale(language);
    _texts = lookupL10n(L10n.delegate.isSupported(locale) ? locale : const Locale('en'));
    final reports = _reports = StreamController();
    _channel.onmessage = ((MessageEvent event) => _hear(event)).toJS;
    void on(String event, void Function() act) => _video.addEventListener(event, ((Event _) => act()).toJS);
    on('loadedmetadata', _opened);
    on('resize', () => _unsized ? _opened() : null);
    on('error', _failed);
    on('seeked', () {
      _look();
      _write();
    });
    for (final event in ['play', 'pause', 'ended', 'waiting', 'playing', 'durationchange']) {
      on(event, _tell);
    }
    // The window went to a screen with HDR, or away from it
    window.matchMedia('(dynamic-range: high)').addEventListener('change', ((Event _) => unawaited(_prepare())).toJS);
    document.addEventListener(
      'fullscreenchange',
      ((Event _) {
        _values['fullscreen'] = document.fullscreenElement != null;
        _tell();
      }).toJS,
    );
    _clock = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_address == null) return;
      _look();
      if (++_ticks % 4 == 0) _tell();
    });
    return reports.stream;
  }

  // The film

  String? _address;
  Duration? _start;

  /// Safari opens a film that is still being written before it knows the size of its picture.
  bool _grows = false, _unsized = false;

  /// Whether pages may read the video: a link is asked for as such first, and then without.
  bool _readable = true;

  static final _isLink = RegExp('^https?:');
  static const _sounds = ['.mp3', '.m4a', '.aac', '.flac', '.ogg', '.oga', '.opus', '.wav'];

  @override
  Future<void> open(String address, {Duration? start, bool loop = false, Duration? grows}) async {
    for (final name in _own) {
      _values.remove(name);
    }
    _tracks.clear();
    _address = address;
    _start = start;
    _grows = grows != null;
    _values['loop-file'] = loop;
    _video.loop = loop;
    _readable = true;
    _position.value = start ?? Duration.zero;
    _fit();
    _load();
  }

  void _load() {
    _times.clear();
    _rate = 0;
    _complained = _unsized = false;
    _video.crossOrigin = _isLink.hasMatch(_address!) && _readable ? 'anonymous' : null;
    _video.src = _address!;
    _video.playbackRate = _number('speed');
    _play();
    _tell();
  }

  Future<void> _play() async {
    try {
      await _video.play().toDart;
    } on Object {
      _tell(); // it was paused or replaced meanwhile, has an error, or waits for a click
    }
  }

  void _opened() {
    _unsized = _grows && _video.videoWidth == 0;
    if (_unsized) return;
    if (_video.videoWidth == 0 && !_sounds.any(_name.toLowerCase().endsWith)) return _fail('unknown_format');
    _fit();
    if (_start ?? _placeOf() case final start? when start > Duration.zero) _video.currentTime = start.asSeconds;
    if (_video.videoWidth > 0) _watch();
    unawaited(_prepare());
    _tell();
  }

  void _failed() {
    if (_address == null) return;
    if (!_isLink.hasMatch(_address!)) return _fail('unknown_format');
    if (!_readable) return _fail('not_a_video');
    _readable = false;
    _load();
  }

  void _fail(String code) {
    final why = _video.error?.message ?? '';
    _files.videos.remove(_address);
    _close();
    _reports?.addError(PlayerException(code, why));
  }

  void _close() {
    _address = null;
    _video.removeAttribute('src');
    _video.load();
    _tracks.clear();
    _write();
    _tell();
  }

  String get _name => _address!.startsWith('blob:')
      ? Uri.decodeComponent(_address!.substring(_address!.indexOf('#') + 1))
      : Uri.tryParse(_address!)?.pathSegments.lastOrNull ?? _address!;

  /// The frame rate: the browser does not tell it, but the time of each frame.
  final List<double> _times = [];
  double _rate = 0;
  void _watch() {
    final address = _address;
    void frame(num now, _FrameFacts of) {
      if (address != _address) return;
      _times.add(of.mediaTime);
      if (_times.length % 8 == 1 && _times.length > 1) _rate = frameRate(_times);
      if (_times.length < 49) _video.requestVideoFrameCallback(frame.toJS);
    }

    _video.requestVideoFrameCallback(frame.toJS);
  }

  // Where films go on, by name and length: a page does not learn more of a file

  static const _places = 'rife-kit.places';
  String get _film => '$_name ${_video.duration.round()}';
  Map<String, Object?> _kept() => jsonDecode(window.localStorage.getItem(_places) ?? '{}') as Map<String, Object?>;
  Duration? _placeOf() => switch (_kept()[_film]) {
    final num at => seconds(at),
    _ => null,
  };
  void _keep(bool on) {
    final places = _kept()..remove(_film);
    if (on) places[_film] = _video.currentTime;
    for (final old in places.keys.take(math.max(0, places.length - 100)).toList()) {
      places.remove(old);
    }
    window.localStorage.setItem(_places, jsonEncode(places));
  }

  // New frames

  String? _model;
  FramePlayer? _frames;

  /// What [_frames] was made for.
  (String, int, int, String)? _made;
  String? _level = Preset.quality.name;
  bool _complained = false;

  @override
  Future<void> smooth(Screen screen, {required String model, int? fps}) {
    _model = model;
    return _prepare();
  }

  @override
  Future<void> unsmooth() async {
    _model = null;
    _apply();
    _tell();
  }

  @override
  Future<void> limit(String? level, {double gap = 0}) async {
    _level = level;
    _apply();
  }

  /// How often the GPU has given up in this page (Engine.play), and since when the present network runs.
  int _less = 0;
  static const _most = 3;
  DateTime? _since;

  /// A network fits one size of video and one kind of light, and stays for the next film like that.
  Future<void> _prepare() async {
    final model = _model;
    if (model == null || _address == null || _video.videoWidth == 0) return;
    final address = _address;
    final String light;
    try {
      light = (await (await engine).hdr(_video).toDart).toDart;
    } on Object catch (error) {
      return _complain(error);
    }
    if (_address != address || _model != model) return;
    final wanted = (model, _video.videoWidth, _video.videoHeight, light);
    if (wanted == _made) return _apply();
    _drop();
    _made = wanted;
    FramePlayer? made;
    try {
      made = await (await engine).play(_video, _picture.newCanvas(), ModelFile.parse(model), _less).toDart;
    } on Object catch (error) {
      if (_made == wanted) _complain(error);
      return;
    }
    if (_made != wanted) return made.stop();
    _since = DateTime.now();
    _frames = made..onerror = ((JSAny error) => _made == wanted ? _complain(error) : null).toJS;
    _apply();
  }

  void _drop() {
    _frames?.stop();
    _frames = _made = null;
    _apply();
  }

  void _complain(Object error) {
    _drop();
    final (name, message) = thrown(error);
    if (name == 'device_failed' && _less < _most) return unawaited(_again());
    if (_complained) return;
    _complained = true;
    _reports?.addError(
      PlayerException(switch (name) {
        'NotSupportedError' => 'no_webgpu',
        _ when !_readable => 'not_readable',
        _ => 'not_smooth',
      }, message),
    );
  }

  /// Another device after the GPU was lost or full. The film goes on meanwhile, as it is. Phones take the GPU from a page that is not seen: that says nothing of its size.
  Future<void> _again() async {
    final long = _since != null && DateTime.now().difference(_since!) > const Duration(seconds: 30);
    _since = null;
    if (document.visibilityState == 'hidden') {
      final seen = Completer<void>();
      document.addEventListener(
        'visibilitychange',
        ((Event _) => seen.complete()).toJS,
        AddEventListenerOptions(once: true),
      );
      await seen.future;
    } else if (!long) {
      ++_less;
      _picture.say(_texts.lessForGpu);
    }
    await _prepare();
  }

  void _apply() {
    final frames = _frames;
    if (frames == null) return;
    final level = _level;
    frames.on = _model != null && level != null;
    if (level != null) frames.wanted = level;
  }

  // Videos in other windows of the browser, which share the GPU

  final _channel = BroadcastChannel('rife-kit.busy');
  final Map<String, (double, DateTime)> _busy = {};
  final _here = '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(0x7fffffff)}';
  void _hear(MessageEvent event) {
    if ((event.data as JSString?)?.toDart.split(' ') case [final who, final share]) {
      _busy[who] = (double.parse(share), DateTime.now());
    }
  }

  @override
  Future<double> othersBusy() async {
    _busy.removeWhere((_, said) => DateTime.now().difference(said.$2) > const Duration(seconds: 4));
    return _busy.values.fold<double>(0, (all, said) => all + said.$1);
  }

  // What it says

  double _number(String name, [double other = 0]) => (_values[name] as num? ?? other).toDouble();

  void _look() {
    if (_address == null) return;
    _position.value = seconds(_video.currentTime);
    final (from, to) = (_values['ab-loop-a'] as num?, _values['ab-loop-b'] as num?);
    if (from != null && to != null && to > from && _video.currentTime >= to) _video.currentTime = from.toDouble();
  }

  void _tell() {
    final reports = _reports;
    if (reports == null || reports.isClosed) return;
    final address = _address;
    final moves = address != null && _video.videoWidth > 0;
    final status = moves ? _frames?.status() : null;
    final made = status != null && status.rate > 0 && status.served > 0;
    final duration = _video.duration, buffered = _video.buffered;
    final fps = made ? status.rate.roundToDouble() : _rate * _number('speed');
    final density = window.devicePixelRatio;
    final said = PlayerStatus(
      address: address,
      title: address == null ? '' : _name,
      paused: _video.paused && !_video.ended,
      ended: _video.ended,
      fullScreen: _values['fullscreen'] == true,
      position: seconds(address == null ? 0 : _video.currentTime),
      duration: address != null && duration.isFinite ? seconds(duration) : Duration.zero,
      width: moves ? _video.videoWidth : 0,
      height: moves ? _video.videoHeight : 0,
      sourceFps: moves ? _rate : 0,
      fps: fps,
      screen: Screen(
        width: (window.screen.width * density).round(),
        height: (window.screen.height * density).round(),
        rate: 60, // new frames are made for the rate nearest to it
      ),
      smoothing: made ? Smoothing(level: status.level, meanMs: status.ms, p95Ms: status.p95) : null,
      enough: status?.enough ?? false,
      shown: made ? fps * (1 - status.late) : null,
      settled: status?.settled ?? true,
      lateBecause: made ? (page: status.turns.missed, gpu: status.turns.behind) : null,
      behind: made ? (ms: 1000 * status.delay, ownThread: status.apart) : null,
      media: Media.of({
        ..._values,
        'track-list': [
          for (final (i, track) in _tracks.indexed)
            {'type': 'sub', 'id': i + 1, 'title': track.name, 'selected': _values['sid'] == i + 1},
        ],
        'playlist': [
          for (final file in _files.videos) {'filename': file, 'current': file == address},
        ],
        'demuxer-cache-time': address != null && buffered.length > 0 ? buffered.end(buffered.length - 1) : 0,
        'paused-for-cache': address != null && !_video.paused && _video.readyState < 3 && _video.readyState > 0,
      }),
    );
    reports.add(said);
    if (said.playing && said.busy > 0) _channel.postMessage('$_here ${said.busy.toStringAsFixed(3)}'.toJS);
  }

  // What it is told

  @override
  Future<Object?> command(List<Object?> command) async {
    switch (command) {
      case ['get_property', final String name]:
        return _property(name);
      case ['set_property', final String name, final value]:
        _set(name, value);
      case ['cycle', 'sub']:
        final next = (_values['sid'] as int? ?? 0) + 1;
        _set('sid', next > _tracks.length ? 'no' : next);
      case ['cycle', 'pause']:
        _set('pause', !_video.paused);
      case ['cycle', 'sub-visibility']:
        _set('sub-visibility', _values['sub-visibility'] == false);
      case ['cycle', final String name]:
        _set(name, _values[name] != true);
      case ['add', final String name, final num by]:
        _set(name, _number(name) + by);
      case ['multiply', final String name, final num by]:
        _set(name, _number(name) * by);
      case ['cycle-values', final String name, ...final values]:
        final at = values.indexWhere((value) => _read(name, value) == _values[name]);
        _set(name, values[(at + 1) % values.length]);
      case ['seek', final num to, ...final how]:
        await _seek(how.any((how) => '$how'.startsWith('absolute')) ? to.toDouble() : _video.currentTime + to);
      case [final String step && ('frame-step' || 'frame-back-step')]:
        _video.pause();
        final rate = _rate > 0 ? _rate : 30;
        // The middle of a frame, whose times are rounded
        final frame = (_video.currentTime * rate + 1e-3).floor() + (step == 'frame-step' ? 1 : -1);
        await _seek((frame + 0.5) / rate);
      case ['ab-loop']:
        final at = _video.currentTime;
        switch ((_values['ab-loop-a'], _values['ab-loop-b'])) {
          case (null, _):
            _set('ab-loop-a', at);
          case (_, null):
            _set('ab-loop-b', at);
          case _:
            _set('ab-loop-a', 'no');
            _set('ab-loop-b', 'no');
        }
      case ['sub-add', final String file, ...]:
        await _addSubtitles(file);
      case ['playlist-play-index', final int index]:
        await open(_files.videos[index]);
      case ['stop']:
        _close();
      case ['write-watch-later-config' || 'delete-watch-later-config']:
        if (_address != null) _keep(command.first == 'write-watch-later-config');
    }
    return null;
  }

  static final _aspects = Media.aspects;

  /// The value that mpv would report for one that is set.
  static Object? _read(String name, Object? value) => switch ((name, value)) {
    (_, 'no') => name == 'loop-file' ? false : null,
    ('loop-file', final value) => value == 'inf' || value == true,
    ('video-aspect-override', final String ratio) => _aspects[ratio],
    ('panscan', final value) => num.parse('$value'),
    _ => value,
  };

  void _set(String name, Object? value) {
    var now = _read(name, value);
    if (now is num) {
      now = switch (name) {
        'volume' => now.clamp(0, 100),
        'speed' => now.clamp(0.25, 4),
        'sub-scale' => now.clamp(0.5, 2.5),
        _ => now,
      };
    }
    if (name == 'pause') {
      now == true ? _video.pause() : _play();
    } else {
      _values[name] = now;
    }
    switch (name) {
      case 'volume' || 'mute':
        // As loud as mpv: what is heard grows with the third power
        _video.volume = math.pow(_number('volume', 100) / 100, 3).toDouble();
        _video.muted = _values['mute'] == true;
      case 'speed':
        _video.playbackRate = _number('speed', 1);
      case 'loop-file':
        _video.loop = now == true;
      case 'video-aspect-override' || 'panscan':
        _fit();
      case 'sid' || 'sub-delay' || 'sub-scale' || 'sub-pos' || 'sub-visibility':
        _write();
    }
    _tell();
  }

  void _fit() =>
      _picture.fit(aspect: (_values['video-aspect-override'] as num?)?.toDouble(), fills: _number('panscan') > 0.5);

  /// Done when the picture is there, so that a hand on the bar does not run ahead of it.
  Future<void> _seek(double to) async {
    if (_address == null || _video.readyState == 0) return;
    final end = _video.duration;
    _video.currentTime = to.clamp(0, end.isFinite ? end : double.infinity);
    final there = Completer<void>();
    for (final event in ['seeked', 'emptied', 'error']) {
      _video.addEventListener(
        event,
        ((Event _) => there.isCompleted ? null : there.complete()).toJS,
        AddEventListenerOptions(once: true),
      );
    }
    await there.future;
    _look();
  }

  Future<Object?> _property(String name) async {
    final file = _address?.startsWith('blob:') == true;
    return switch (name) {
      'file-size' when file => (await (await window.fetch(_address!.toJS).toDart).blob().toDart).size,
      'file-format' => _name.contains('.') ? _name.split('.').last : null,
      'duration' => _video.duration.isFinite ? _video.duration : null,
      'track-list' => [
        if (_video.videoWidth > 0)
          <String, Object?>{
            'type': 'video',
            'selected': true,
            'demux-w': _video.videoWidth,
            'demux-h': _video.videoHeight,
            'demux-fps': _rate,
          },
      ],
      _ => null,
    };
  }

  // Subtitles

  final List<({String name, List<Cue> cues})> _tracks = [];
  bool _drawing = false;

  Future<void> _addSubtitles(String address) async {
    final at = address.indexOf('#');
    final bytes = (await (await window.fetch(address.toJS).toDart).arrayBuffer().toDart);
    _tracks.add((name: Uri.decodeComponent(address.substring(at + 1)), cues: readSubtitles(_decode(bytes))));
    _set('sid', _tracks.length);
  }

  /// Files without a sign of their encoding are UTF-8 or, from China, GB 18030.
  static String _decode(JSArrayBuffer bytes) {
    final start = bytes.toDart.asUint8List();
    final encodings = switch (start) {
      [0xFF, 0xFE, ...] => ['utf-16le'],
      [0xFE, 0xFF, ...] => ['utf-16be'],
      _ => ['utf-8', 'gb18030'],
    };
    for (final name in encodings) {
      try {
        return TextDecoder(name, TextDecoderOptions(fatal: true)).decode(bytes);
      } on Object {
        continue;
      }
    }
    return TextDecoder('utf-8').decode(bytes);
  }

  /// The texts of this moment, and again with every picture of the screen while there are some to come.
  void _write() {
    final id = _values['sid'] as int?;
    final track = id == null || id > _tracks.length || _values['sub-visibility'] == false ? null : _tracks[id - 1];
    final now = seconds(_video.currentTime - _number('sub-delay'));
    final cues = [
      for (final cue in track?.cues ?? const <Cue>[])
        if (cue.from <= now && now < cue.to) cue,
    ];
    _picture.texts(
      above: [
        for (final cue in cues)
          if (cue.top) cue.text,
      ],
      below: [
        for (final cue in cues)
          if (!cue.top) cue.text,
      ],
      size: _number('sub-scale', 1),
      height: _number('sub-pos', 100),
    );
    if (track == null || _drawing) return;
    _drawing = true;
    window.requestAnimationFrame(
      ((num _) {
        _drawing = false;
        _write();
      }).toJS,
    );
  }

  // Pictures

  @override
  Future<Uint8List?> picture() async => _address == null ? null : _still(_video, 1);

  /// A second element, which has nothing to do but to be somewhere else.
  HTMLVideoElement? _elsewhere;
  bool _looking = false;

  @override
  Future<Uint8List?> glance(Duration at) async {
    final address = _address;
    // A link would be loaded a second time
    if (address == null || !address.startsWith('blob:') || _video.videoWidth == 0 || _looking) return null;
    _looking = true;
    try {
      final other = _elsewhere ??= HTMLVideoElement()
        ..muted = true
        ..preload = 'auto';
      if (other.src != address) other.src = address;
      final there = Completer<bool>();
      for (final event in ['seeked', 'error']) {
        other.addEventListener(
          event,
          ((Event _) => there.isCompleted ? null : there.complete(event == 'seeked')).toJS,
          AddEventListenerOptions(once: true),
        );
      }
      other.currentTime = at.asSeconds;
      return await there.future ? await _still(other, 320 / math.max(320, other.videoWidth)) : null;
    } finally {
      _looking = false;
    }
  }

  static Future<Uint8List?> _still(HTMLVideoElement video, double scale) async {
    final width = (video.videoWidth * scale).round(), height = (video.videoHeight * scale).round();
    if (width == 0) return null;
    final canvas = OffscreenCanvas(width, height);
    (canvas.getContext('2d')! as OffscreenCanvasRenderingContext2D).drawImage(video, 0, 0, width, height);
    try {
      final blob = await canvas.convertToBlob(ImageEncodeOptions(type: 'image/jpeg', quality: 0.9)).toDart;
      return (await blob.arrayBuffer().toDart).toDart.asUint8List();
    } on Object {
      return null; // the site of a link does not let pages read it
    }
  }

  /// Flutter draws the controls, and there is no other program with keys of its own.
  @override
  Future<void> key(String name) async {}
  @override
  Future<void> lay(int layer, Drawing? drawing) async {}

  @override
  Future<void> quit() async {
    _clock?.cancel();
    _drop();
    if (_address != null) _close();
    final reports = _reports;
    _reports = null;
    await reports?.close();
  }
}

/// `VideoFrameCallbackMetadata`, which package:web leaves out.
extension type _FrameFacts._(JSObject _) implements JSObject {
  external double get mediaTime;
}
