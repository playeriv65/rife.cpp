import 'dart:math' as math;

/// The best level for which the whole way to the screen has time, of [levels] that are chosen automatically: 0 is the fastest. The filter sees only its own work;
/// decoding, copies and drawing share the GPU with it, and when they come too late a faster level gives them room.
///
/// It may begin at a fast one, when nobody knows yet what the computer can do: then it soon goes up, until a step proves too much.
///
/// Down after two bad seconds, up one step after a long quiet time, which doubles every time that the step proves too much.
class LevelLimit {
  /// Share of lost frames that a viewer notices.
  static const _bad = 0.05;
  static const _firstQuiet = 60, _longestQuiet = 960, _climbQuiet = 8;

  /// Seconds after a change that say nothing yet about it.
  static const _settle = 3;

  final int levels;
  LevelLimit(this.levels) : _best = levels - 1, _quietNeeded = _firstQuiet;
  LevelLimit.climbing(this.levels) : _best = math.min(1, levels - 1), _quietNeeded = _climbQuiet;

  int _best;
  int get best => _best;

  /// Whether even the fastest level leaves too little time.
  bool get exhausted => _exhausted;
  bool _exhausted = false;

  int _quietNeeded;
  int _badSeconds = 0, _quietSeconds = 0, _sinceChange = _settle;

  /// Whether it began low and has not found its place yet.
  bool get climbing => _quietNeeded == _climbQuiet && _best != levels - 1;

  /// Something else than the GPU decided about the last frames: a jump, a pause, a window that is dragged.
  void disturbed() => _badSeconds = _sinceChange = 0;

  /// A second of undisturbed playback with new frames of the level [used], of whose frames the share [lost] did not reach the screen.
  void second(double lost, int used) {
    if (_sinceChange++ < _settle) return;
    if (lost <= _bad) {
      _badSeconds = 0;
      if (++_quietSeconds < _quietNeeded || _best == levels - 1) return;
      _change(_best + 1);
      return;
    }
    if (++_badSeconds < 2) return;
    _quietNeeded = math.max(_quietNeeded, _firstQuiet); // the climb is over
    // Soon after a step up it was that step
    if (_quietSeconds < _firstQuiet && _quietNeeded < _longestQuiet && _raised) _quietNeeded *= 2;
    if (used <= 0) {
      _exhausted = true;
      _badSeconds = 0;
    } else {
      _change(used - 1);
    }
  }

  bool _raised = false;
  void _change(int best) {
    _raised = best > _best;
    _best = best;
    _badSeconds = _quietSeconds = _sinceChange = 0;
  }
}
