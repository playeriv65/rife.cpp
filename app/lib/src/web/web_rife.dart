import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart';

import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';
import 'engine.dart';
import 'site.dart';
import 'web_comparisons.dart';

/// The actions of docs/cli.md that the app uses, done by the engine for browsers.
class WebRife implements Rife {
  /// Of this program.
  final String version;
  WebRife(this.version);

  /// GitHub lets no page read the files of a release, so every model is a file of the site too.
  late final Future<List<Json>> _models = () async {
    final answer = await window.fetch(siteFile('models.json').toJS).toDart;
    if (!answer.ok) throw const RifeException('model_missing', 'models.json');
    final all = ((jsonDecode((await answer.text().toDart).toDart) as Json)['models']! as List).cast<Json>();
    return [
      for (final model in all)
        if (model['input'] != 'rgb') model, // the original weights: slower, and not what a page is for
    ];
  }();

  Future<String> get _recommendedId async => (await _models).firstWhere(_recommended)['id']! as String;
  static bool _recommended(Json model) => (model['tags'] as List?)?.contains('recommended') == true;
  static String _file(Json model) => '${siteFile(model['url']! as String)}#${model['sha256']}';
  Future<ModelFile> _named(Object? id) async =>
      ModelFile.parse(_file((await _models).firstWhere((model) => model['id'] == id)));

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) async {
    final aborter = AbortController();
    abort?.then((_) => aborter.abort());
    final progress = ((double share) => onProgress?.call((fraction: share, remaining: null))).toJS;
    try {
      switch (action) {
        case 'actions':
          return {'version': version, 'actions': actions(await _recommendedId)};
        case 'device.list':
          return {
            'items': [await _describe()],
          };
        case 'device.describe':
          return await _describe();
        case 'device.rates':
          return ((await (await engine).rates().toDart).dartify()! as Map).cast<String, Object?>();
        case 'device.presets':
          if (arguments['known'] case final String known) {
            final renewed = await (await engine).renewed(await _named(arguments['model']), known).toDart;
            return {'sizes': jsonDecode(renewed.toDart)};
          }
          final brief = arguments['extent'] == 'brief';
          return await _presets(await _named(arguments['model']), brief, onProgress, onFields, aborter.signal);
        case 'video.probe':
          return ((await (await engine).probe(arguments['input']! as String).toDart).dartify()! as Map)
              .cast<String, Object?>();
        case 'video.interpolate' || 'video.slow_motion':
          final all = withDefaults(action, arguments, await _recommendedId);
          return await _interpolate(all, onProgress, onNotKept, aborter.signal, await _named(all['model']));
        case 'video.compare':
          return await _compare(arguments, onProgress, aborter.signal, await _named(arguments['model']));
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
        'QuotaExceededError' => 'disk_full',
        'NetworkError' => 'no_connection',
        _ when _codes.hasMatch(name) => name,
        _ => 'internal',
      }, message.isEmpty ? name : message);
    }
    throw RifeException('unknown_action', action);
  }

  /// The engine names its own errors as docs/cli.md does.
  static final _codes = RegExp(r'^[a-z_]+$');

  /// Those with options, and the options that a page has: test/web/web_rife_test.dart compares them with the contract. One GPU is all that a browser shows.
  static List<Json> actions(String model) {
    final network = {
      'model': {'type': 'string', 'default': model, 'values_from': 'model.list'},
    };
    const level = {
      'type': 'string',
      'default': 'quality',
      'examples': ['smooth', 'balanced', 'quality', '720/4', 'all/4'],
    };
    Json action(String id, Json properties) => {
      'id': id,
      'parameters': {'type': 'object', 'properties': properties},
    };
    return [
      action('device.presets', {
        ...network,
        'device': {'type': 'string', 'default': '0'},
        'extent': {
          'type': 'string',
          'default': 'all',
          'enum': ['all', 'brief'],
        },
        'known': {'type': 'string'},
      }),
      action('video.interpolate', {
        'input': {'type': 'string'},
        'fps': {
          'type': 'string',
          'default': '60',
          'examples': ['23.976', '24', '25', '29.97', '30', '50', '59.94', '60', '2x', '4x'],
        },
        ...network,
        'level': level,
      }),
      action('video.slow_motion', {
        'input': {'type': 'string'},
        'slowdown': {
          'type': 'number',
          'default': 2,
          'examples': [2, 4, 8],
        },
        'sound': {
          'type': 'string',
          'default': 'slow',
          'enum': ['slow', 'keep', 'none'],
        },
        'fps': {
          'type': 'string',
          'examples': ['60', '2x'],
        },
        ...network,
        'level': level,
      }),
    ];
  }

  /// Options that are not said are the default ones, as `rife` has it.
  static Json withDefaults(String action, Json arguments, String model) {
    final parameters = actions(model).firstWhere((a) => a['id'] == action)['parameters']! as Json;
    return {
      for (final MapEntry(:key, :value) in (parameters['properties']! as Json).entries)
        key: ?(value! as Json)['default'],
      ...arguments,
    };
  }

  static JSFunction _telling(void Function(RunProgress)? onProgress) {
    void told(double fraction, [double? remaining]) =>
        onProgress?.call((fraction: fraction, remaining: remaining == null ? null : seconds(remaining)));
    return told.toJS;
  }

  /// `output`: that of [WebComparisons].
  static Future<Json> _compare(
    Json arguments,
    void Function(RunProgress)? onProgress,
    AbortSignal signal,
    ModelFile model,
  ) async {
    final [set, file] = (arguments['output']! as String).split('/');
    final job = Conversion(level: arguments['level']! as String)
      ..fps = '60'
      ..right = arguments['right']! as String;
    final input = arguments['input']! as String;
    final made = await (await engine).compare(input, model, job, set, file, _telling(onProgress), signal).toDart;
    return {'output': WebComparisons.named(made.toDart, file)};
  }

  static Future<Json> _interpolate(
    Json arguments,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    AbortSignal signal,
    ModelFile model,
  ) async {
    final input = arguments['input']! as String;
    final job = Conversion(level: arguments['level']! as String);
    if (arguments['fps'] case final String fps) job.fps = fps;
    if (arguments['slowdown'] case final num times) {
      job
        ..slowdown = times
        ..sound = arguments['sound']! as String;
    }
    void lost(JSArray<JSString> what) => onNotKept?.call([for (final one in what.toDart) one.toDart]);
    final name = Uri.decodeComponent(Uri.parse(input).fragment);
    final made = await (await engine)
        .interpolate(input, name, model, job, _telling(onProgress), lost.toJS, signal)
        .toDart;
    final result = (made.dartify()! as Map).cast<String, Object?>();
    return {...result, 'output': '${result['output']}#${Uri.encodeComponent(result['name']! as String)}'};
  }

  /// `device.presets` of docs/cli.md. The page waits for the GPU and copies nothing.
  static Future<Json> _presets(
    ModelFile model,
    bool brief,
    void Function(RunProgress)? onProgress,
    void Function(Json fields)? onFields,
    AbortSignal signal,
  ) async {
    final lines = [
      1080,
      if (!brief && !byFinger) ...const [1440, 2160], // a phone plays larger films in the size of its screen
    ];
    final sizes = <Json>[];
    var hint = -1, settled = true;
    final fields = <String, Object?>{};
    // Those of the engine are about one size, and each stays until there is a newer one
    void told(String json) {
      for (final MapEntry(:key, :value) in (jsonDecode(json) as Json).entries) {
        fields[key] = key == 'sizes' ? [...sizes, ...value! as List] : value;
      }
      onFields?.call({...fields});
    }

    for (final (i, height) in lines.indexed) {
      final size = FrameSize(width: height * 16 ~/ 9, height: height, hint: hint, brief: brief);
      final SizeTimes found;
      try {
        found = await (await engine).presets(model, size, signal, told.toJS).toDart;
      } on Object catch (error) {
        // A phone may have no room for the larger ones: what is known of the others counts
        if (sizes.isEmpty || thrown(error).$1 == 'AbortError') rethrow;
        break;
      }
      hint = found.place;
      settled = settled && found.settled;
      sizes.add(jsonDecode(found.json) as Json);
      onFields?.call({
        ...fields,
        'sizes': [...sizes],
      });
      onProgress?.call((fraction: (i + 1) / lines.length, remaining: null));
    }
    final rates = ((await (await engine).rates().toDart).dartify()! as Map).cast<String, Object?>();
    return {'cpu_mean_ms': 0, 'settled': settled, 'sizes': sizes, 'rates': rates};
  }

  Future<List<Json>> _list({required bool all}) async => [
    for (final model in await _models)
      if (await _levelsHere(model) case final levels?)
        _network(model, _recommended(model) ? 'built_in' : 'installed', levels: levels, removable: !_recommended(model))
      else if (_recommended(model))
        _network(model, 'built_in')
      else if (all)
        _network(model, 'available'),
  ];

  /// The file says it, so it has to be in the browser.
  static Future<List<Json>?> _levelsHere(Json model) async {
    final file = ModelFile.parse(_file(model));
    return (await (await engine).has(file).toDart).toDart
        ? [...jsonDecode((await (await engine).levels(file).toDart).toDart) as List]
        : null;
  }

  static Json _network(Json model, String state, {List<Json>? levels, bool removable = false}) {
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
      if (state != 'available') 'file': _file(model),
      'levels': ?levels,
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
        if (facts case {
          'shared_in': final String place,
          'group_memory_ns': final num memory,
          'group_buffer_ns': final num buffer,
        })
          feature(
            'shared_in',
            'values that a workgroup shares lie in',
            'var<workgroup> / var<storage>',
            'used',
            value: '$place: ${memory.round()} / ${buffer.round()} ns',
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
  }) async* {
    final all = (await engine).frames(
      input,
      FrameChoice(start: start.asSeconds, fps: fps, width: width, height: height),
    );
    try {
      for (var picture = await all.next().toDart; picture != null; picture = await all.next().toDart) {
        yield picture.toDart;
      }
    } on Object catch (error) {
      final (name, message) = thrown(error);
      throw RifeException(name, message);
    } finally {
      all.stop();
    }
  }
}
