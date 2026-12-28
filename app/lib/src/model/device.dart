import 'action.dart';

/// What the engine does with a feature of a GPU.
enum Use {
  needed('needed'),
  used('used'),
  onRequest('on_request'),
  notUsed('not_used');

  /// As the program calls it.
  final String code;
  const Use(this.code);
}

typedef Feature = ({String id, String name, String technical, String value, bool present, Use use});

/// A level at a size of video, with the time for a new frame before and after `device.tune`.
typedef Gain = ({int lines, String level, double beforeMs, double afterMs});

/// What `device.tune` has found; not [current]: for another driver or version, so nobody uses it.
class Tuned {
  final bool current;
  final List<Gain> gains;
  Tuned.fromJson(Json json)
    : current = json['current']! as bool,
      gains = [
        for (final item in (json['items']! as List).cast<Json>())
          (
            lines: item['height']! as int,
            level: item['level']! as String,
            beforeMs: (item['before_ms']! as num).toDouble(),
            afterMs: (item['after_ms']! as num).toDouble(),
          ),
      ];

  /// For every size of video the level that gains most, if one does.
  List<Gain> get best => [
    for (final lines in {for (final gain in gains) gain.lines})
      ?gains
          .where((gain) => gain.lines == lines && gain.afterMs < gain.beforeMs)
          .fold<Gain?>(null, (a, b) => a != null && a.afterMs / a.beforeMs <= b.afterMs / b.beforeMs ? a : b),
  ];
}

/// A GPU: the result of `device.describe` (docs/cli.md).
class Device {
  final String id;
  final String name;
  final String? uuid;

  /// null in a browser, which does not tell it, nor the memory; [browser] is there instead.
  final String? driver;
  final String? vulkan;
  final double? memoryGb;
  final String? browser;

  /// The convolutions it runs: `matrix 16x16x16` or `plain`, with an NPU beside it `matrix 64x64x16 + Hexagon v81 1f3a5c7e`.
  final String kernels;

  /// `discrete`, `integrated`, `virtual`, `cpu` or `other`; null: a browser does not tell.
  final String? kind;

  /// Why the engine does not run there; null if it does.
  final String? missing;
  final List<Feature> features;

  /// null: `device.tune` has not run there.
  final Tuned? tuned;

  /// As the program gave it.
  final Json json;

  Device.fromJson(this.json)
    : id = json['id']! as String,
      name = json['name']! as String,
      uuid = json['uuid'] as String?,
      driver = json['driver'] as String?,
      kernels = json['kernels']! as String,
      kind = json['kind'] as String?,
      vulkan = json['vulkan'] as String?,
      memoryGb = (json['memory_gb'] as num?)?.toDouble(),
      browser = json['browser'] as String?,
      missing = json['missing'] as String?,
      tuned = json['tuned'] == null ? null : Tuned.fromJson(json['tuned']! as Json),
      features = [
        for (final feature in (json['features']! as List).cast<Json>())
          (
            id: feature['id']! as String,
            name: feature['name']! as String,
            technical: feature['technical']! as String,
            value: feature['value']! as String,
            present: feature['present']! as bool,
            use: Use.values.firstWhere((use) => use.code == feature['use']),
          ),
      ];

  /// The processor of the computer, which computes where no GPU can.
  bool get isProcessor => id == processorId;
  static const processorId = 'cpu';

  bool has(String feature) => features.any((f) => f.id == feature && f.present);

  /// Whether the NPU computes together with the GPU.
  bool get usesNpu => features.any((f) => f.id == 'dsp' && f.present && f.use == Use.used);

  /// Why not, where it has failed.
  String? get whyNoNpu =>
      [for (final feature in (json['features']! as List).cast<Json>()) ?feature['why'] as String?].firstOrNull;
}

/// What a GPU reaches in small kernels: the result of `device.rates`. Null: it does not have that.
class Rates {
  final double? readGbS, writeGbS, copyGbS;
  final double? fp16Tflops, fp32Tflops, matrixTflops, matrixInt8Tops;
  final double? gsamplesS;
  final double? megahertz;

  /// As the program gave it.
  final Json json;

  Rates.fromJson(this.json)
    : readGbS = _number(json['read_gb_s']),
      writeGbS = _number(json['write_gb_s']),
      copyGbS = _number(json['copy_gb_s']),
      fp16Tflops = _number(json['fp16_tflops']),
      fp32Tflops = _number(json['fp32_tflops']),
      matrixTflops = _number(json['matrix_tflops']),
      matrixInt8Tops = _number(json['matrix_int8_tops']),
      gsamplesS = _number(json['gsamples_s']),
      megahertz = _number(json['megahertz']);

  static double? _number(Object? value) => (value as num?)?.toDouble();
}
