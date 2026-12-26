/// Why new frames are missing in a picture. web/src/shortfall.ts says the same for the extension; both are tested with
/// test/data/shortfall.json.
enum Shortfall {
  /// The other method in the right half takes as much of the GPU again.
  comparison,

  /// New frames for another video at the same time.
  videos,

  /// The level needs more time than there is.
  level,

  /// The GPU had time: decoding, drawing or another program was late.
  late;

  static const _few = 0.05; // of the frames, which nobody notices
  static const _full = 0.95; // of the time of the GPU
  static const _counts = 0.1;

  /// [missed]: share of the frames that did not come. [busy]: share of its time that the GPU needs for all new frames of this video, by the times that were
  /// measured, and [others] for those of other videos. [compares]: whether another method makes a half. [tooSlow]: whether the level is known to be too slow
  /// without that. null: nothing is missing.
  static Shortfall? of({
    required double missed,
    required double busy,
    double others = 0,
    bool compares = false,
    bool tooSlow = false,
  }) {
    if (missed <= _few) return null;
    if (busy + others < _full) return late;
    if (others >= _counts) return videos;
    return compares && !tooSlow ? comparison : level;
  }
}

/// Says when frames are missing for so long that it is no accident, and every reason once per video.
class ShortfallWatch {
  static const _settle = 3, _long = 3; // s

  int _quiet = _settle, _bad = 0;
  final _said = <Shortfall>{};

  /// Something changed: the next seconds say nothing yet.
  void disturbed() {
    _quiet = _settle;
    _bad = 0;
  }

  /// Another video.
  void begin() {
    disturbed();
    _said.clear();
  }

  /// A second of playback with nothing left that would make it faster by itself. True: ask for the reason now.
  bool second(double missed) {
    if (_quiet-- > 0) return false;
    if (missed <= Shortfall._few) _bad = 0;
    return missed > Shortfall._few && ++_bad % _long == 0;
  }

  /// Whether this reason is new.
  bool says(Shortfall why) => _said.add(why);
}
