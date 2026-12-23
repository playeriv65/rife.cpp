import 'dart:math' as math;

import 'smoothing.dart';

/// The best quality for which the whole way to the screen has time. The plugin sees only its own work; decoding, copies and
/// drawing share the GPU with it, and when they come too late a faster quality gives them room.
///
/// It may begin at a fast quality, when nobody knows yet what the computer can do: then it soon goes up, until a step proves too much.
///
/// Down after two bad seconds, up one step after a long quiet time, which doubles every time that the step proves too much.
class QualityLimit {
  /// Share of lost frames that a viewer notices.
  static const _bad = 0.05;
  static const _firstQuiet = 60, _longestQuiet = 960, _climbQuiet = 8;

  /// Seconds after a change that say nothing yet about it.
  static const _settle = 3;

  QualityLimit() : _best = Quality.best, _quietNeeded = _firstQuiet;
  QualityLimit.climbing() : _best = Quality.fast, _quietNeeded = _climbQuiet;

  Quality _best;
  Quality get best => _best;

  /// Whether even the fastest quality leaves too little time.
  bool get exhausted => _exhausted;
  bool _exhausted = false;

  int _quietNeeded;
  int _badSeconds = 0, _quietSeconds = 0, _sinceChange = _settle;

  /// Whether it began low and has not found its place yet.
  bool get climbing => _quietNeeded == _climbQuiet && _best != Quality.best;

  /// Something else than the GPU decided about the last frames: a jump, a pause, a window that is dragged.
  void disturbed() => _badSeconds = _sinceChange = 0;

  /// A second of undisturbed playback with new frames of the quality [used], of whose frames the share [lost] did not reach
  /// the screen.
  void second(double lost, Quality used) {
    if (_sinceChange++ < _settle) return;
    if (lost <= _bad) {
      _badSeconds = 0;
      if (++_quietSeconds < _quietNeeded || _best == Quality.best) return;
      _change(Quality.values[_best.index + 1]);
      return;
    }
    if (++_badSeconds < 2) return;
    _quietNeeded = math.max(_quietNeeded, _firstQuiet); // the climb is over
    // Soon after a step up it was that step
    if (_quietSeconds < _firstQuiet && _quietNeeded < _longestQuiet && _raised) _quietNeeded *= 2;
    // Not lower than this for a size of video that has fewer qualities
    if (used == Quality.fastest || used.index > _best.index) {
      _exhausted = true;
      _badSeconds = 0;
    } else {
      _change(Quality.values[used.index - 1]);
    }
  }

  bool _raised = false;
  void _change(Quality best) {
    _raised = best.index > _best.index;
    _best = best;
    _badSeconds = _quietSeconds = _sinceChange = 0;
  }
}
