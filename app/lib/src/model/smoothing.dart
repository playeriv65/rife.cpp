import 'dart:math' as math;

import 'action.dart';

/// How much of the network makes the new frames, by the names of the program and the plugin, the fastest first.
enum Quality {
  fastest,
  fast,
  balanced,
  high,
  best;

  static Quality? of(Object? name) => values.asNameMap()[name];
}

/// What the right half of the picture shows while the left one has new frames.
enum RightHalf {
  /// The last frame of the film, as a player without new frames has it.
  film,

  /// New frames by other methods, which take a CPU longer than the film lasts: computed before, for the demo alone.
  /// Optical flow of OpenCV
  dis,

  /// Motion compensation in blocks, as papers and patents about TV chips describe it
  memc;

  bool get prepared => this != film;
}

/// What the speed test found about a quality, in milliseconds per new frame.
class Speed {
  /// Of the GPU alone when it works without a pause: at the few frames of a video it lowers its clock and would look slower
  /// than it is.
  final double gpuMs;
  final double gpuP95Ms;

  /// Copying and waiting around the GPU, which is the same for every quality and overlaps with its work.
  final double cpuMs;

  /// New frames in a second of nothing else.
  double get newFps => 1000 / gpuMs;
  const Speed({required this.gpuMs, required this.gpuP95Ms, required this.cpuMs});

  Speed.fromJson(Json json)
    : this(
        gpuMs: (json['gpu_mean_ms']! as num).toDouble(),
        gpuP95Ms: (json['gpu_p95_ms']! as num).toDouble(),
        cpuMs: (json['cpu_mean_ms']! as num).toDouble(),
      );

  Json toJson() => {'gpu_mean_ms': gpuMs, 'gpu_p95_ms': gpuP95Ms, 'cpu_mean_ms': cpuMs};

  /// The speed on the [way] from this one, 0, to the [other], 1.
  Speed towards(Speed other, double way) {
    double between(double a, double b) => a + way * (b - a);
    return Speed(
      gpuMs: between(gpuMs, other.gpuMs),
      gpuP95Ms: between(gpuP95Ms, other.gpuP95Ms),
      cpuMs: between(cpuMs, other.cpuMs),
    );
  }

  Speed atLeast(Speed? other) => other == null
      ? this
      : Speed(gpuMs: math.max(gpuMs, other.gpuMs), gpuP95Ms: math.max(gpuP95Ms, other.gpuP95Ms), cpuMs: cpuMs);
}

/// What making new frames has cost in the last [seconds], as the plugin says.
class Smoothing {
  static const seconds = 2;

  /// In use now: at most the chosen one, a faster one where that is too slow.
  final Quality quality;

  /// Per new frame.
  final double meanMs;
  final double p95Ms;

  /// New frames that were not made, because even the fastest quality was too slow.
  final int leftOut;

  const Smoothing({required this.quality, required this.meanMs, required this.p95Ms, this.leftOut = 0});

  /// From the file that the plugin writes; null for anything else.
  static Smoothing? fromJson(Json json) => switch (json) {
    {
      'quality': final String quality,
      'mean_ms': final num mean,
      'p95_ms': final num p95,
      'left_out': final int leftOut,
    } =>
      Smoothing(
        quality: Quality.values.byName(quality),
        meanMs: mean.toDouble(),
        p95Ms: p95.toDouble(),
        leftOut: leftOut,
      ),
    _ => null,
  };
}
