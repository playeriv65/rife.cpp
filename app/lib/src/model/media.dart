import 'video_info.dart';

/// A sound, subtitle or picture track of the file that plays.
class Track {
  final int id;
  final String? title;

  /// A code like `eng`.
  final String? language;
  final String? codec;
  final bool selected;
  const Track({required this.id, this.title, this.language, this.codec, this.selected = false});
}

class Chapter {
  final String title;
  final Duration start;
  const Chapter(this.title, this.start);
}

/// A file of the list that plays one after the other.
class Entry {
  final String address;
  final bool current;
  const Entry(this.address, {this.current = false});
}

/// What the player can be set to, by its names in mpv.
enum Setting {
  volume('volume'),

  /// The largest volume in percent.
  loudest('volume-max'),
  muted('mute'),
  soundTrack('aid'),
  soundDelay('audio-delay'),
  subtitles('sid'),
  subtitlesShown('sub-visibility'),
  subtitleDelay('sub-delay'),
  subtitleSize('sub-scale'),

  /// From 0, the top, to 100, the bottom.
  subtitlePlace('sub-pos'),
  speed('speed'),
  repeat('loop-file'),
  sectionStart('ab-loop-a'),
  sectionEnd('ab-loop-b'),
  aspect('video-aspect-override'),
  crop('video-crop'),
  rotation('video-rotate'),

  /// 1: the picture covers the whole window, and what is outside of it is cut off.
  fill('panscan');

  final String property;
  const Setting(this.property);
}

/// What plays and how the player is set, as it reports it.
class Media {
  final double volume;
  final double loudest;
  final bool muted;
  final double speed;
  final List<Track> sound;
  final List<Track> subtitles;
  final bool subtitlesShown;
  final double soundDelay;
  final double subtitleDelay;
  final double subtitleSize;
  final List<Chapter> chapters;
  final List<Entry> entries;
  final bool repeats;
  final Duration? sectionStart;
  final Duration? sectionEnd;

  /// Width over height that was chosen, like `16:9`; null: as the video says.
  final String? aspect;

  /// The part of the picture that is shown, as mpv writes it: `1920x800+0+140`; empty: all.
  final String crop;
  final int rotation;
  final bool fills;

  /// How far the file is read.
  final Duration buffered;

  /// Whether playback waits for the network.
  final bool waits;

  /// What decodes the video; null: the processor.
  final String? decoder;
  final String? codec;

  /// Frames that did not reach the screen since the file was opened.
  final int dropped;

  const Media({
    this.volume = 100,
    this.loudest = 100,
    this.muted = false,
    this.speed = 1,
    this.sound = const [],
    this.subtitles = const [],
    this.subtitlesShown = true,
    this.soundDelay = 0,
    this.subtitleDelay = 0,
    this.subtitleSize = 1,
    this.chapters = const [],
    this.entries = const [],
    this.repeats = false,
    this.sectionStart,
    this.sectionEnd,
    this.aspect,
    this.crop = '',
    this.rotation = 0,
    this.fills = false,
    this.buffered = Duration.zero,
    this.waits = false,
    this.decoder,
    this.codec,
    this.dropped = 0,
  });

  /// The properties that [Media.of] reads.
  static final properties = [
    for (final setting in Setting.values)
      if (setting != Setting.subtitlePlace && setting != Setting.soundTrack && setting != Setting.subtitles)
        setting.property,
    'track-list',
    'chapter-list',
    'playlist',
    'paused-for-cache',
    'hwdec-current',
    'current-tracks/video/codec',
  ];

  /// From the values of mpv's properties by name.
  factory Media.of(Map<String, Object?> values) {
    double number(String name, [double other = 0]) => (values[name] as num? ?? other).toDouble();
    Duration? time(String name) => switch (values[name]) {
      final num at => seconds(at),
      _ => null,
    };
    List<Track> tracks(String kind) => [
      for (final track in _list(values['track-list']))
        if (track['type'] == kind)
          Track(
            id: track['id']! as int,
            title: track['title'] as String?,
            language: track['lang'] as String?,
            codec: track['codec'] as String?,
            selected: track['selected'] == true,
          ),
    ];
    return Media(
      volume: number('volume', 100),
      loudest: number('volume-max', 100),
      muted: values['mute'] == true,
      speed: number('speed', 1),
      sound: tracks('audio'),
      subtitles: tracks('sub'),
      subtitlesShown: values['sub-visibility'] != false,
      soundDelay: number('audio-delay'),
      subtitleDelay: number('sub-delay'),
      subtitleSize: number('sub-scale', 1),
      chapters: [
        for (final chapter in _list(values['chapter-list']))
          Chapter(chapter['title'] as String? ?? '', seconds(chapter['time'] as num? ?? 0)),
      ],
      entries: [
        for (final entry in _list(values['playlist']))
          Entry(entry['filename'] as String? ?? '', current: entry['current'] == true),
      ],
      repeats: !const [null, false, 'no', 0].contains(values['loop-file']),
      sectionStart: time('ab-loop-a'),
      sectionEnd: time('ab-loop-b'),
      aspect: _aspect(values['video-aspect-override']),
      crop: values['video-crop'] as String? ?? '',
      rotation: number('video-rotate').toInt(),
      fills: number('panscan') > 0.5,
      buffered: seconds(number('demuxer-cache-time')),
      waits: values['paused-for-cache'] == true,
      decoder: switch (values['hwdec-current']) {
        final String name when name.isNotEmpty && name != 'no' => name,
        _ => null,
      },
      codec: values['current-tracks/video/codec'] as String?,
      dropped: number('frame-drop-count').toInt(),
    );
  }

  static Iterable<Map<String, Object?>> _list(Object? value) =>
      (value as List<Object?>? ?? const []).cast<Map<String, Object?>>();

  /// The ratios that can be chosen.
  static const aspects = {'16:9': 16 / 9, '4:3': 4 / 3, '2.35:1': 2.35};
  static String? _aspect(Object? value) => switch (value) {
    final num ratio when ratio > 0 =>
      aspects.entries.where((entry) => (entry.value - ratio).abs() < 0.01).firstOrNull?.key,
    _ => null,
  };
}

/// The middle of a picture of [width] x [height] whose width over height is [ratio], as mpv's `video-crop` takes it: without the black
/// bars that are part of many films.
String cropTo(double ratio, int width, int height) {
  int even(double size) => size ~/ 2 * 2;
  final (w, h) = width / height > ratio ? (even(height * ratio), height) : (width, even(width / ratio));
  return '${w}x$h+${(width - w) ~/ 2}+${(height - h) ~/ 2}';
}
