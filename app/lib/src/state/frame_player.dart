import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:async/async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../model/video_info.dart';
import '../ports/rife.dart';

/// A video to show; it is played [slowdown] times slower than normal.
typedef Clip = ({String path, VideoInfo info, double slowdown});

/// Shows one or more videos frame by frame, all at the same moment. The last one, at normal speed, sets the frame rate: at
/// each of its frames the others show the picture they have at that time.
class FramePlayer extends ChangeNotifier {
  /// How many pictures are kept before and after the present ones.
  static const _kept = 8;

  final Rife _rife;
  final List<Clip> clips;
  late final _ticker = Ticker(_onTick);

  /// The pictures at [position], one per clip.
  List<ui.Image> images = const [];
  int position = 0;
  RifeException? error;
  double _speed = 1;

  final _behind = Queue<List<ui.Image>>();
  final _ahead = Queue<List<ui.Image>>();
  StreamSubscription<List<ui.Image>>? _source;
  Completer<void>? _arrival;
  ({int width, int height})? _size;
  bool _seeking = false;

  /// Where the last seek goes.
  int _goal = 0;
  bool _ended = false;
  bool _disposed = false;

  /// The time and position from which playing counts; null until the first tick.
  (Duration, int)? _playStart;

  FramePlayer(this._rife, this.clips);

  VideoInfo get _info => clips.last.info;
  double get fps => _info.fps;
  double get aspectRatio => _info.width / _info.height;
  int get length => math.max(1, (_info.duration.asSeconds * fps).round());
  Duration timeOf(int position) => seconds(position / fps);
  bool get playing => _ticker.isActive;
  bool get _atEnd => position >= length - 1 || _ended && _ahead.isEmpty;

  double get speed => _speed;
  set speed(double value) {
    _speed = value;
    _playStart = null;
    notifyListeners();
  }

  /// Reads the pictures at the size [shown], in device pixels, or that of the video if it is smaller.
  void resize(ui.Size shown) {
    final scale = math.min(1.0, shown.width / _info.width);
    final size = (
      width: math.max(1, (_info.width * scale).round()),
      height: math.max(1, (_info.height * scale).round()),
    );
    if (size == _size) return;
    _size = size;
    unawaited(seek(position));
  }

  Future<void> play() async {
    if (_atEnd) await seek(0);
    if (_disposed || playing) return;
    _playStart = null;
    unawaited(_ticker.start());
    notifyListeners();
  }

  void pause() {
    if (!playing) return;
    _ticker.stop();
    notifyListeners();
  }

  void step(int frames) {
    pause();
    if (frames == 1 && !_seeking && _ahead.isNotEmpty) {
      _showNext();
    } else if (frames == -1 && !_seeking && _behind.isNotEmpty) {
      _ahead.addFirst(images);
      images = _behind.removeLast();
      position--;
      notifyListeners();
    } else {
      unawaited(seek((_seeking ? _goal : position) + frames));
    }
  }

  /// Goes to [target]. While one seek is reading, only the last of the following ones counts.
  Future<void> seek(int target) async {
    _goal = target.clamp(0, length - 1);
    if (_seeking) return;
    _seeking = true;
    int reading;
    do {
      reading = _goal;
      _open(reading);
      final arrival = _arrival = Completer();
      await arrival.future;
      if (_ahead.isEmpty) continue; // the video ended or failed
      _disposeImages(images);
      images = _ahead.removeFirst();
      position = reading;
      notifyListeners();
    } while (_goal != reading && !_disposed);
    _seeking = false;
    _playStart = null;
  }

  void _open(int at) {
    _close();
    _ended = false;
    final (:width, :height) = _size!;
    final time = timeOf(at);
    _source =
        StreamZip([
              for (final clip in clips)
                _rife.frames(
                  clip.path,
                  start: time * (1 / clip.slowdown),
                  fps: fps * clip.slowdown,
                  width: width,
                  height: height,
                ),
            ])
            .asyncMap((frames) => Future.wait(frames.map((f) => _decode(f, width, height))))
            .listen(
              (images) {
                _ahead.add(images);
                if (_ahead.length >= _kept) _source!.pause();
                _arrived();
              },
              onError: (Object e) {
                error = e as RifeException;
                notifyListeners();
                _arrived();
              },
              onDone: () {
                _ended = true;
                _arrived();
              },
              cancelOnError: true,
            );
  }

  void _arrived() {
    if (_arrival case Completer(isCompleted: false) && final arrival) arrival.complete();
  }

  static Future<ui.Image> _decode(Uint8List rgba, int width, int height) {
    final image = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, width, height, ui.PixelFormat.rgba8888, image.complete);
    return image.future;
  }

  void _showNext() {
    _behind.add(images);
    if (_behind.length > _kept) _disposeImages(_behind.removeFirst());
    images = _ahead.removeFirst();
    position++;
    if (_source!.isPaused && _ahead.length < _kept) _source!.resume();
    notifyListeners();
  }

  void _onTick(Duration elapsed) {
    if (_seeking) return;
    final (since, from) = _playStart ??= (elapsed, position);
    final due = from + ((elapsed - since).asSeconds * fps * speed).round();
    while (position < due && _ahead.isNotEmpty) {
      _showNext();
    }
    if (_atEnd) {
      pause();
    } else if (position < due) {
      _playStart = null; // reading is behind: go on from here instead of jumping
    }
  }

  static void _disposeImages(List<ui.Image> images) {
    for (final image in images) {
      image.dispose();
    }
  }

  void _close() {
    unawaited(_source?.cancel());
    for (final queue in [_behind, _ahead]) {
      queue.forEach(_disposeImages);
      queue.clear();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    _arrived();
    _disposeImages(images);
    _ticker.dispose();
    super.dispose();
  }
}
