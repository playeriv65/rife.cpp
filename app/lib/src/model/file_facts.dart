import 'video_info.dart';

/// What a file is, for a person who wonders: from the values of mpv's [properties] by name.
class FileFacts {
  static const properties = ['file-size', 'file-format', 'duration', 'track-list', 'video-params'];

  /// Bytes; null for a link.
  final int? size;
  final Duration? duration;

  /// The name of the container, like `mkv`.
  final String? container;
  final ({String codec, int width, int height, double fps, String? hdr})? video;
  final ({String codec, int channels, int rate})? sound;
  const FileFacts({this.size, this.duration, this.container, this.video, this.sound});

  /// Of everything in the file, in bits per second.
  double? get bitrate => switch ((size, duration)) {
    (final size?, final duration?) when duration > Duration.zero => size * 8e6 / duration.inMicroseconds,
    _ => null,
  };

  factory FileFacts.of(Map<String, Object?> values) {
    Map<String, Object?>? track(String kind) => (values['track-list'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .where((track) => track['type'] == kind && track['selected'] == true)
        .firstOrNull;
    int number(Map<String, Object?> track, String name) => (track[name] as num? ?? 0).toInt();
    String codec(Map<String, Object?> track) => (track['codec'] as String? ?? '').toUpperCase();
    return FileFacts(
      size: values['file-size'] as int?,
      duration: switch (values['duration']) {
        final num length => seconds(length),
        _ => null,
      },
      container: (values['file-format'] as String?)?.split(',').first,
      video: switch (track('video')) {
        final video? => (
          codec: codec(video),
          width: number(video, 'demux-w'),
          height: number(video, 'demux-h'),
          fps: (video['demux-fps'] as num? ?? 0).toDouble(),
          hdr: switch ((values['video-params'] as Map?)?['gamma']) {
            'pq' => 'HDR10',
            'hlg' => 'HLG',
            _ => null,
          },
        ),
        null => null,
      },
      sound: switch (track('audio')) {
        final sound? => (
          codec: codec(sound),
          channels: number(sound, 'demux-channel-count'),
          rate: number(sound, 'demux-samplerate'),
        ),
        null => null,
      },
    );
  }
}
