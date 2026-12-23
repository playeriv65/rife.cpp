import 'dart:math' as math;

import 'smoothing.dart';

/// What a player says about itself.
class PlayerStatus {
  /// File or link that is open.
  final String? address;
  final String title;
  final bool paused;

  /// Whether it stands at the end of the video.
  final bool ended;
  final bool fullScreen;
  final Duration position;
  final Duration duration;
  final int width;
  final int height;

  /// Frames per second of the video, and after the filters.
  final double sourceFps;
  final double fps;

  /// While new frames are made.
  final Smoothing? smoothing;

  /// How many frames are new in a second: from 24 to 60 all that are shown but one of every two of the video.
  double get newFps => smoothing == null ? 0 : math.max(0, fps - sourceFps / 2);

  /// Share of the new frames that were not there in time, because they took too long or were left out for that reason.
  double get missed {
    final wanted = newFps * Smoothing.seconds;
    if (smoothing case Smoothing(:final late, :final leftOut) when wanted > 0) {
      return ((late * (wanted - leftOut) + leftOut) / wanted).clamp(0, 1);
    }
    return 0;
  }

  bool get playing => address != null && !paused && !ended;

  const PlayerStatus({
    this.address,
    this.title = '',
    this.paused = false,
    this.ended = false,
    this.fullScreen = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.sourceFps = 0,
    this.fps = 0,
    this.smoothing,
  });
}
