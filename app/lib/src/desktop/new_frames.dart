import 'dart:convert';
import 'dart:io';

import '../model/action.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';

/// What the filters need of mpv.
abstract interface class MpvCommands {
  Future<bool> command(List<Object?> command);
  Future<Object?> property(String name);
}

/// What a filter says about itself, once a second. [fps]: how many frames there should be in a second of the video, if it does not
/// put out one for each of them.
/// [error]: why there are none any more.
typedef Said = ({Smoothing? smoothing, bool enough, String? error, double? fps});

/// The filter of mpv that makes new frames.
abstract interface class NewFrames {
  static const label = 'rife';

  /// Puts it into mpv, or changes the one that is there; false if this mpv has no such filter. For the rest see `Player.smooth`.
  Future<bool> start(MpvCommands mpv, Screen screen, {required String model, int? fps});
  Future<void> stop(MpvCommands mpv);

  /// See `Player.limit`.
  Future<void> limit(MpvCommands mpv, Quality? best, {double gap = 0});

  /// See `Player.compare`.
  Future<void> compare(MpvCommands mpv, RightHalf? right);

  /// How fast the video plays: 2 is twice as fast.
  Future<void> speed(MpvCommands mpv, double speed);

  /// Whether mpv is on its way to another place of the video.
  void jumping(bool on);

  Future<Said> read(MpvCommands mpv);

  /// The name with which mpv logs what it says.
  String get logs;
  void dispose();
}

/// The filter `rife` of our own mpv (players/mpv).
class RifeFilter implements NewFrames {
  final String library;
  final String cache;

  /// The highest clock of an Adreno GPU while it makes them; null: as its driver wants.
  final int? megahertz;
  RifeFilter({required this.library, required this.cache, this.megahertz});

  /// Of the time between two frames on the screen, for the new ones. That is much, but the panel lowers the quality when too
  /// little is left for decoding and drawing (model/quality_limit.dart). On a Radeon 780M a 4K film in high quality needs it and
  /// loses no frame.
  static const _share = 0.95;

  /// What the filter has; null while there is none.
  (Screen, String, int?)? _made;
  Map<String, String> _told = {};

  /// What it should have.
  final Map<String, String> _wanted = {
    'enabled': 'yes',
    'quality': Quality.best.name,
    'gap': '0.0',
    'speed': '1.0',
    'compare': 'no',
  };

  /// All frames left out until now, in the last seconds.
  final List<int> _leftOut = [];

  @override
  String get logs => 'rife';

  @override
  Future<bool> start(MpvCommands mpv, Screen screen, {required String model, int? fps}) async {
    if (_made case (final before, final beforeModel, final beforeFps)?
        when before.width == screen.width &&
            before.height == screen.height &&
            beforeModel == model &&
            beforeFps == fps) {
      _made = (screen, model, fps);
      _wanted['display'] = '${screen.rate}';
      await _tell(mpv);
      return true;
    }
    _wanted['display'] = '${screen.rate}';
    final taken = await mpv.command([
      'set_property',
      'vf',
      [
        {
          'name': 'rife',
          'label': NewFrames.label,
          'params': {
            'library': library,
            'model': model,
            'cache': cache,
            'quality': _wanted['quality'],
            'display': _wanted['display'],
            'max-width': '${screen.width}',
            'max-height': '${screen.height}',
            'share': '$_share',
            if (fps != null) 'fps': '$fps',
            if (megahertz != null) 'gpu-mhz': '$megahertz',
          },
        },
      ],
    ]);
    _leftOut.clear();
    if (!taken) return false;
    _made = (screen, model, fps);
    _told = {
      'enabled': 'yes',
      'gap': '0.0',
      'speed': '1.0',
      'compare': 'no',
      for (final name in ['quality', 'display']) name: _wanted[name]!,
    };
    await _tell(mpv);
    return true;
  }

  @override
  Future<void> stop(MpvCommands mpv) async {
    _made = null;
    await mpv.command(['set_property', 'vf', <Object>[]]);
  }

  @override
  Future<void> limit(MpvCommands mpv, Quality? best, {double gap = 0}) {
    _wanted['enabled'] = best == null ? 'no' : 'yes';
    if (best != null) _wanted['quality'] = best.name;
    _wanted['gap'] = '$gap';
    return _tell(mpv);
  }

  @override
  Future<void> compare(MpvCommands mpv, RightHalf? right) {
    _wanted['compare'] = right?.name ?? 'no';
    return _tell(mpv);
  }

  @override
  Future<void> speed(MpvCommands mpv, double speed) {
    _wanted['speed'] = '$speed';
    return _tell(mpv);
  }

  /// The filter lives through a jump, and the frames on the way do not reach it.
  @override
  void jumping(bool on) {}

  Future<void> _tell(MpvCommands mpv) async {
    if (_made == null) return;
    for (final MapEntry(:key, :value) in _wanted.entries) {
      if (_told[key] == value) continue;
      _told[key] = value;
      await mpv.command(['vf-command', NewFrames.label, key, value]);
    }
  }

  @override
  Future<Said> read(MpvCommands mpv) async {
    final said = await mpv.property('vf-metadata/${NewFrames.label}');
    if (said is! Map) return (smoothing: null, enough: false, error: null, fps: null);
    double number(String name) => double.tryParse('${said[name]}') ?? 0;
    final state = said['state'];
    _leftOut.add(number('left-out').toInt());
    if (_leftOut.length > Smoothing.seconds + 1) _leftOut.removeAt(0);
    return (
      smoothing: state == 'working'
          ? Smoothing(
              quality: Quality.of(said['quality']) ?? Quality.best,
              meanMs: number('frame-mean-ms'),
              p95Ms: number('frame-p95-ms'),
              leftOut: _leftOut.last - _leftOut.first,
            )
          : null,
      enough: state == 'enough',
      error: state == 'failed' ? '${said['error'] ?? ''}' : null,
      fps: state == 'working' ? number('fps') : null,
    );
  }

  @override
  void dispose() {}
}

/// The VapourSynth plugin in an mpv of the system: a script is its filter, and two files are how it is spoken to.
class VapourSynthFilter implements NewFrames {
  /// The plugin writes into the first how it does, and reads from the second how good its frames may be.
  final File _status, _limit;

  /// [files]: where they may be, without an ending.
  VapourSynthFilter(String files) : _status = File('$files.json'), _limit = File('$files.limit');

  String _wanted = '${Quality.best.name} 0.0';
  RightHalf? _right;
  bool _jumping = false;

  @override
  String get logs => 'vapoursynth';

  @override
  Future<bool> start(MpvCommands mpv, Screen screen, {required String model, int? fps}) => mpv.command([
    'set_property',
    'vf',
    [
      {
        'name': 'vapoursynth',
        'label': NewFrames.label,
        'params': {
          'file': '~~/rife.vpy',
          // By default as many as the CPU has threads. A change of the filter throws them away, and [limit] has to wait for them
          'concurrent-frames': '6',
          'user-data': jsonEncode({
            'Status': _status.path,
            'Limit': _limit.path,
            'Model': model,
            'Fps_Out': fps ?? 'auto',
            'Display': screen.rate,
            'Screen_W': screen.width,
            'Screen_H': screen.height,
          }),
        },
      },
    ],
  ]);

  @override
  Future<void> stop(MpvCommands mpv) async {
    await mpv.command(['set_property', 'vf', <Object>[]]);
    // Of a video that needed no new frames, for which nothing runs that would do it
    if (_status.existsSync()) _status.deleteSync();
  }

  @override
  Future<void> limit(MpvCommands mpv, Quality? best, {double gap = 0}) async {
    _wanted = '${best?.name ?? 'none'} $gap';
    _write();
  }

  @override
  Future<void> compare(MpvCommands mpv, RightHalf? right) async {
    _right = right;
    _write();
  }

  @override
  Future<void> speed(MpvCommands mpv, double speed) async {}

  /// On its way to an exact place mpv decodes from the last key frame before it. All these frames go through the filter and
  /// nobody sees them, so none are added; and the first picture comes sooner without.
  @override
  void jumping(bool on) {
    _jumping = on;
    _write();
  }

  void _write() => _limit.writeAsStringSync(_jumping ? 'none' : [_wanted, ?_right?.name].join(' '));

  @override
  Future<Said> read(MpvCommands mpv) async {
    try {
      final said = jsonDecode(await _status.readAsString()) as Json;
      final error = said['error'] as String?;
      final none = said['new_frames'] == false;
      return (smoothing: Smoothing.fromJson(said), enough: none && error == null, error: error, fps: null);
    } on FileSystemException {
      return (smoothing: null, enough: false, error: null, fps: null); // off, or the first new frame is still to come
    }
  }

  @override
  void dispose() {
    for (final file in [_status, _limit]) {
      if (file.existsSync()) file.deleteSync();
    }
  }
}
