import 'action.dart';

/// What people choose among, by the names of the program: how much of its time the GPU may spend on new frames. Which level of the network that is,
/// the speed test says. A level is a text like `720/4`: at most so many lines of the picture, `all` of them, and the block after which it stops.
enum Preset {
  smooth,
  balanced,
  quality;

  static Preset? of(Object? name) => values.asNameMap()[name];
}

/// The levels that a network has for pictures of up to so many [lines], the fastest first.
class SizeLevels {
  final int lines;
  final List<String> all;

  /// Those that are taken without being named: more time for the others gives no better picture.
  final List<String> automatic;

  /// Where nobody has timed the GPU.
  final Map<Preset, String> presets;

  SizeLevels.fromJson(Json json)
    : lines = json['lines']! as int,
      all = [...json['all']! as List],
      automatic = [...json['automatic']! as List],
      presets = {for (final preset in Preset.values) preset: json[preset.name]! as String};
}

/// What the right half of the picture shows while the left one has new frames.
enum RightHalf {
  /// The frame of the film that is nearest in time, as it is.
  film,

  /// New frames by other methods, made beside the left ones from the same two frames of the film.
  /// Optical flow
  dis,

  /// Motion compensation in blocks, as papers and patents about TV chips describe it
  memc,
}

/// Of [sizes] the smallest that so many [lines] fit into, else the largest.
T? forLines<T>(List<T> sizes, int lines, int Function(T size) of) =>
    sizes.where((size) => of(size) >= lines).firstOrNull ?? sizes.lastOrNull;

/// What the speed test found about a level, in milliseconds per new frame.
class Speed {
  /// Of the GPU alone when it works without a pause: at the few frames of a video it lowers its clock and would look slower
  /// than it is.
  final double meanMs;

  /// 99 of 100 take no longer.
  final double p99Ms;

  /// New frames in a second of nothing else.
  double get newFps => 1000 / meanMs;

  Speed.fromJson(Json json)
    : meanMs = (json['gpu_mean_ms']! as num).toDouble(),
      p99Ms = (json['gpu_p99_ms']! as num).toDouble();
}

/// What the speed test found for pictures of up to so many [lines]. It times only the levels that it has to: of the others it is known that they take
/// more or less than one of these.
class SizeSpeeds {
  final int lines;
  final Map<String, Speed> levels;
  final Map<int, ({Map<Preset, String> levels, bool keepsUp})> _presets;

  SizeSpeeds.fromJson(Json json)
    : lines = json['lines']! as int,
      levels = {
        for (final item in (json['items']! as List).cast<Json>()) item['level']! as String: Speed.fromJson(item),
      },
      _presets = {
        for (final item in (json['presets']! as List).cast<Json>())
          item['fps']! as int: (
            levels: {
              for (final preset in Preset.values)
                if (item[preset.name] case final String level) preset: level,
            },
            keepsUp: item['keeps_up']! as bool,
          ),
      };

  /// Those that were timed, the fastest first.
  List<MapEntry<String, Speed>> get byTime =>
      [...levels.entries]..sort((a, b) => a.value.meanMs.compareTo(b.value.meanMs));

  String of(Preset preset, {int fps = 60}) => _presets[fps]!.levels[preset]!;

  /// The same while the test runs: null as long as another level can still take its place.
  String? foundOf(Preset preset, {int fps = 60}) => _presets[fps]?.levels[preset];

  /// Whether there is a level that is fast enough.
  bool keepsUp({int fps = 60}) => _presets[fps]!.keepsUp;

  /// Whether no other level will be timed.
  bool get over => _presets.values.every((one) => one.levels.length == Preset.values.length);
}

/// How far the time of a level is.
enum Timing {
  /// Nobody has measured.
  none,
  waiting,
  running,
  done,
}

/// A level at a size of video, on this computer.
class LevelState {
  final Timing timing;

  /// Until there is a new one that of the test before; null: it was not timed.
  final Speed? speed;

  /// By frames per second, once it is [Timing.done]: whether the GPU has the time for it, also where that follows from another level; null: nobody knows.
  final Map<int, bool?> keepsUp;
  const LevelState(this.timing, {this.speed, this.keepsUp = const {}});
}

/// How far a preset is from being used in a film.
enum Readiness {
  waiting,

  /// The driver translates its kernels for this GPU.
  compiling,
  measuring,
  ready,
}

/// A preset on this computer.
class PresetState {
  final Readiness readiness;

  /// Known before a test too: that of the test before, or what the network says; null before there is a network.
  final String? level;

  /// 99 of 100 new frames take no longer; null before the first test.
  final double? p99Ms;

  /// While they are compiled: how many are done, and how many there are.
  final (int done, int needed)? kernels;

  /// Whether the GPU has the time for new frames of this level.
  final bool keepsUp;

  /// Whether more time would give no better picture: every better level is one that has to be named.
  final bool isBest;
  const PresetState(this.readiness, {this.level, this.p99Ms, this.kernels, this.keepsUp = true, this.isBest = false});
}

/// What making new frames has cost in the last [seconds], as the plugin says.
class Smoothing {
  static const seconds = 2;

  /// In use now: that of the preset or a faster one, or the one that was named.
  final String level;

  /// Per new frame.
  final double meanMs;
  final double p95Ms;

  /// New frames that were not made, because there was no time for them.
  final int leftOut;

  const Smoothing({required this.level, required this.meanMs, required this.p95Ms, this.leftOut = 0});

  /// From the file that the plugin writes; null for anything else.
  static Smoothing? fromJson(Json json) => switch (json) {
    {'level': final String level, 'mean_ms': final num mean, 'p95_ms': final num p95, 'left_out': final int leftOut} =>
      Smoothing(level: level, meanMs: mean.toDouble(), p95Ms: p95.toDouble(), leftOut: leftOut),
    _ => null,
  };
}
