import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/act.dart';
import '../ports/handheld.dart';
import 'controls.dart';

/// What a finger that goes up or down changes.
enum Swipe { brightness, volume }

/// What fingers do on the film: a tap shows the controls and hides them, a double tap at a side jumps, in the middle it pauses, a finger that goes
/// up or down changes brightness (left) or volume (right), one that goes sideways the place, and one that rests makes the film fast.
///
/// Places and ways are shares of the picture's size.
class Touch extends ChangeNotifier {
  final Controls _controls;
  final Handheld _handheld;
  Touch(this._controls, this._handheld);

  static const step = 10;
  static const fastSpeed = 2.0;
  static const _side = 1 / 3;
  static const _moment = Duration(milliseconds: 800);

  /// How much of the film one finger's way over the whole width is.
  static const _across = Duration(seconds: 90);

  void tap(double x) {
    if (_skipped != 0 && _directionAt(x) == _skipped.sign) return _skip(_skipped.sign); // more of the same
    if (_controls.panel != null) {
      _controls.toggle(null);
    } else {
      _controls.shown ? _controls.sleep() : _controls.wake();
    }
  }

  void doubleTap(double x) {
    final direction = _directionAt(x);
    direction == 0 ? _controls.act(Act.playPause) : _skip(direction);
  }

  int _directionAt(double x) => x < _side
      ? -1
      : x > 1 - _side
      ? 1
      : 0;

  /// The seconds that the last double taps have jumped together; 0: a moment has passed since.
  int get skipped => _skipped;
  int _skipped = 0;
  Timer? _over;

  void _skip(int direction) {
    if (_skipped.sign != direction) _skipped = 0;
    _skipped += direction * step;
    _controls.playback.player.command(['seek', direction * step, 'relative+exact']);
    _over?.cancel();
    _over = Timer(_moment, () {
      _skipped = 0;
      notifyListeners();
    });
    notifyListeners();
  }

  /// What is changed now, and how far up it is; null: nothing.
  ({Swipe what, double value})? get swiped => _swiped;
  ({Swipe what, double value})? _swiped;
  int _swipes = 0;

  Future<void> startSwipe(double x) async {
    final mine = ++_swipes;
    final what = x < 0.5 ? Swipe.brightness : Swipe.volume;
    final value = switch (what) {
      Swipe.volume => await _handheld.volume,
      Swipe.brightness => await _handheld.brightness ?? 0.5, // Android does not say how bright its automatic is
    };
    if (mine != _swipes) return; // the finger is gone
    _swiped = (what: what, value: value);
    notifyListeners();
  }

  /// The finger went up by this share of the height.
  void swipe(double up) {
    if (_swiped case (:final what, value: final before)) {
      final value = (before + up).clamp(0.0, 1.0);
      _swiped = (what: what, value: value);
      what == Swipe.volume ? _handheld.setVolume(value) : _handheld.setBrightness(value);
      notifyListeners();
    }
  }

  void endSwipe() {
    _swipes++;
    _swiped = null;
    notifyListeners();
  }

  Duration? _from;
  void startSlide() => _from = _controls.playback.player.position.value;

  /// The finger is this share of the width away from where it began.
  void slide(double way) {
    final from = _from, length = _controls.playback.status.duration;
    if (from == null || length == Duration.zero) return;
    final to = from + _across * way;
    _controls.drag(
      to < Duration.zero
          ? Duration.zero
          : to > length
          ? length
          : to,
    );
  }

  void endSlide() {
    _from = null;
    _controls.drop();
  }

  /// Whether a finger rests on the film.
  bool get fast => _before != null;
  double? _before;

  void hold() {
    if (!_controls.playback.status.playing) return;
    _before = _controls.media.speed;
    _controls.playback.player.command(['set_property', 'speed', fastSpeed]);
    notifyListeners();
  }

  void release() {
    final before = _before;
    if (before == null) return;
    _before = null;
    _controls.playback.player.command(['set_property', 'speed', before]);
    notifyListeners();
  }

  @override
  void dispose() {
    _over?.cancel();
    super.dispose();
  }
}
