import 'action.dart';

/// What `video.probe` says about a video.
class VideoInfo {
  final int width;
  final int height;
  final double fps;
  final Duration duration;

  const VideoInfo({required this.width, required this.height, required this.fps, required this.duration});

  factory VideoInfo.fromJson(Json json) => VideoInfo(
    width: (json['width'] as num).toInt(), // in a browser every number is a double
    height: (json['height'] as num).toInt(),
    fps: (json['fps'] as num).toDouble(),
    duration: seconds(json['duration_s'] as num),
  );
}

Duration seconds(num s) => Duration(microseconds: (s * Duration.microsecondsPerSecond).round());

extension InSeconds on Duration {
  double get asSeconds => inMicroseconds / Duration.microsecondsPerSecond;
}
