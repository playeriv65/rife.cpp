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

  /// Frames that were not shown, and shown later than they should have been.
  final int dropped;
  final int delayed;

  /// While new frames are made.
  final Smoothing? smoothing;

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
    this.dropped = 0,
    this.delayed = 0,
    this.smoothing,
  });
}
