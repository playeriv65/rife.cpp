import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart';

import '../model/action.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'engine.dart';

/// The actions about the GPU and the models (docs/cli.md), done by the engine for browsers. Files are not written yet.
class WebRife implements Rife {
  /// Of this program.
  final String version;
  WebRife(this.version);

  /// The models beside the page, in the form of models/models.json. GitHub lets no page read the files of a release, so every one is a file of this site.
  late final Future<List<Json>> _models = () async {
    final answer = await window.fetch('models/models.json'.toJS).toDart;
    if (!answer.ok) throw const RifeException('model_missing', 'models/models.json');
    return ((jsonDecode((await answer.text().toDart).toDart) as Json)['models']! as List).cast<Json>();
  }();

  static bool _recommended(Json model) => (model['tags'] as List?)?.contains('recommended') == true;
  static String _file(Json model) =>
      'models/${Uri.parse(model['url']! as String).pathSegments.last}#${model['sha256']}';
  Future<ModelFile> _named(Object? id) async =>
      ModelFile.parse(_file((await _models).firstWhere((model) => model['id'] == id)));

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    void Function(RunProgress)? onProgress,
    Future<void>? abort,
  }) async {
    final aborter = AbortController();
    abort?.then((_) => aborter.abort());
    final progress = ((double share) => onProgress?.call((fraction: share, remaining: null))).toJS;
    try {
      switch (action) {
        case 'actions':
          return {
            'version': version,
            'actions': [_action('device.benchmark', (await _models).firstWhere(_recommended)['id']! as String)],
          };
        case 'device.list':
          return {
            'items': [await _describe()],
          };
        case 'device.describe':
          return await _describe();
        case 'device.rates':
          return ((await (await engine).rates().toDart).dartify()! as Map).cast<String, Object?>();
        case 'device.benchmark':
          final times = await (await engine)
              .benchmark(
                await _named(arguments['model']),
                BenchmarkSize(
                  width: arguments['width']! as int,
                  height: arguments['height']! as int,
                  seconds: arguments['seconds']! as num,
                ),
                progress,
                aborter.signal,
              )
              .toDart;
          return {'items': _items(times.toDart)};
        case 'model.list':
          return {'items': await _list(all: arguments['which'] == 'all')};
        case 'model.download':
          await (await engine).load(await _named(arguments['model']), progress, aborter.signal).toDart;
          return {};
        case 'model.remove':
          await (await engine).remove(await _named(arguments['model'])).toDart;
          return {};
      }
    } on RifeException {
      rethrow;
    } on Object catch (error) {
      final (name, message) = thrown(error);
      throw RifeException(switch (name) {
        'NotSupportedError' => 'no_webgpu',
        'AbortError' => 'cancelled',
        'DataError' => 'download_damaged',
        _ when action.startsWith('model.') => 'no_connection',
        _ => 'device_failed',
      }, message);
    }
    throw RifeException('unknown_action', action);
  }

  static Json _action(String id, String model) => {
    'id': id,
    'parameters': {
      'properties': {
        'model': {'default': model, 'values_from': 'model.list'},
        'device': {'default': '0'},
      },
    },
  };

  /// The best level is the best quality; where there are fewer of them, the lower names are missing (src/core/quality.h).
  static List<Json> _items(List<LevelTime> times) => [
    for (final (i, time) in times.indexed)
      if (i + Quality.values.length >= times.length)
        {
          'quality': Quality.values[i + Quality.values.length - times.length].name,
          'gpu_mean_ms': time.mean,
          'gpu_p95_ms': time.p95,
          'cpu_mean_ms': 0, // the page waits for the GPU and copies nothing
        },
  ];

  Future<List<Json>> _list({required bool all}) async => [
    for (final model in await _models)
      if (_recommended(model))
        _network(model, 'built_in', here: true)
      else if ((await (await engine).has(ModelFile.parse(_file(model))).toDart).toDart)
        _network(model, 'installed', here: true, removable: true)
      else if (all)
        _network(model, 'available'),
  ];

  static Json _network(Json model, String state, {bool here = false, bool removable = false}) {
    final description = model['description']! as Json;
    return {
      'id': model['id'],
      'name': model['name'],
      'date': model['date'],
      'tags': model['tags'],
      'unfinished': (model['tags'] as List?)?.contains('unfinished') == true,
      'description': description['en-US'],
      'descriptions': description,
      'size_mb': (model['size']! as num) / (1 << 20),
      'state': state,
      'removable': removable,
      if (here) 'file': _file(model),
    };
  }

  Future<Json> _describe() async {
    final facts = ((await (await engine).describe().toDart).dartify()! as Map).cast<String, Object?>();
    String word(String name) => facts[name] as String? ?? '';
    final software = facts['software'] == true || word('architecture') == 'swiftshader';
    final vendor = switch (word('vendor')) {
      'nvidia' || 'amd' => word('vendor').toUpperCase(),
      final short when short.length < 4 => short.toUpperCase(),
      final name => '${name[0].toUpperCase()}${name.substring(1)}',
    };
    final family = [
      for (final part in word('architecture').split('-'))
        if (part.isNotEmpty) '${part[0].toUpperCase()}${part.substring(1)}',
    ].join(' ');
    Json feature(String id, String name, String technical, String use, {bool present = true, String value = ''}) => {
      'id': id,
      'name': name,
      'technical': technical,
      'use': use,
      'present': present,
      'value': value,
    };
    final lanes = (facts['subgroups'] as List?)?.cast<num>().map((n) => n.toInt()).toList();
    return {
      'id': '0',
      'name': word('description').isNotEmpty ? word('description') : [vendor, family].where((s) => s != '').join(' '),
      // What is measured counts for this browser, which compiles the kernels
      'uuid': [
        for (final name in ['vendor', 'architecture', 'description', 'browser']) word(name),
      ].join(' ').trim(),
      'driver': null,
      'browser': word('browser'),
      'kernels': 'plain',
      if (software) 'kind': 'cpu',
      'missing': facts['missing'],
      'features': [
        feature('fp16', '16-bit arithmetic', 'shader-f16', 'used', present: facts['fp16'] == true),
        feature(
          'small_images',
          'writes 16-bit images',
          'texture-formats-tier1',
          'used',
          present: facts['small_images'] == true,
        ),
        feature('timestamps', 'timestamps', 'timestamp-query', 'used', present: facts['timestamps'] == true),
        feature(
          'subgroups',
          'subgroups',
          'subgroups',
          'not_used',
          present: lanes != null,
          value: lanes == null ? '' : ({...lanes}.join('–')),
        ),
        feature(
          'group_memory',
          'workgroup memory',
          'maxComputeWorkgroupStorageSize',
          'used',
          value: '${(facts['group_memory']! as num) ~/ 1024} KB',
        ),
      ],
    };
  }

  @override
  Stream<Uint8List> frames(
    String input, {
    required Duration start,
    required double fps,
    required int width,
    required int height,
  }) => throw UnsupportedError('no tools in a page yet');
}
