// What `rife actions` and the lists return, for the stand-ins of the program (docs/cli.md).

const _input = {'type': 'string', 'description': 'video file'};
const _output = {'type': 'string', 'description': 'file to write'};
const _network = {
  'model': {
    'type': 'string',
    'default': 'rife-4.25-lite-enhanced',
    'values_from': 'model.list',
    'description': 'network',
  },
  'level': {
    'type': 'string',
    'default': 'quality',
    'examples': ['smooth', 'balanced', 'quality', '720/4', 'all/4'],
    'description': 'speed or quality',
  },
  'device': _device,
};
const _device = {'type': 'string', 'default': '0', 'values_from': 'device.list', 'description': 'GPU'};

Map<String, Object> _action(String id, String description, Map<String, Object> properties, {bool writes = true}) => {
  'id': id,
  'description': description,
  'risk': writes ? 'write' : 'read',
  'parameters': {
    'type': 'object',
    'required': [if (properties.containsKey('input')) 'input'],
    'properties': properties,
  },
};

final actions = [
  _action('device.list', 'Lists the GPUs.', const {}, writes: false),
  _action('device.describe', 'Describes a GPU.', const {'device': _device}, writes: false),
  _action('device.rates', 'Measures a GPU.', const {'device': _device}, writes: false),
  _action('model.list', 'Lists the models.', const {
    'which': {
      'type': 'string',
      'default': 'installed',
      'enum': ['installed', 'all'],
      'description': 'also those to download',
    },
  }, writes: false),
  _action('model.download', 'Downloads a model.', const {
    'model': {'type': 'string', 'description': 'network'},
  }),
  _action('model.remove', 'Deletes a model.', const {
    'model': {'type': 'string', 'values_from': 'model.list', 'description': 'network'},
  }),
  _action('device.presets', 'Finds out what the presets are on a GPU.', const {
    'model': {
      'type': 'string',
      'default': 'rife-4.25-lite-enhanced',
      'values_from': 'model.list',
      'description': 'network',
    },
    'device': _device,
    'extent': {
      'type': 'string',
      'default': 'all',
      'enum': ['all', 'brief'],
      'description': 'how much',
    },
    'known': {'type': 'string', 'description': 'sizes of an earlier result'},
  }, writes: false),
  _action('video.probe', 'Describes a video.', const {'input': _input}, writes: false),
  _action('video.interpolate', 'Gives a video another frame rate with new frames.', const {
    'input': _input,
    'output': _output,
    'fps': {
      'type': 'string',
      'default': '60',
      'examples': ['23.976', '24', '25', '29.97', '30', '50', '59.94', '60', '2x', '4x'],
      'description': 'frames per second or a multiple',
    },
    'format': {
      'type': 'string',
      'default': 'source',
      'enum': ['source', 'editing'],
      'description': 'codec of the result',
    },
    ..._network,
  }),
  _action('video.slow_motion', 'Slows a video down with new frames.', const {
    'input': _input,
    'output': _output,
    'slowdown': {
      'type': 'number',
      'default': 2,
      'minimum': 1,
      'examples': [2, 4, 8],
      'description': 'times as long',
    },
    'fps': {
      'type': 'string',
      'examples': ['60', '2x'],
      'description': 'frames per second or a multiple',
    },
    'sound': {
      'type': 'string',
      'default': 'slow',
      'enum': ['slow', 'keep', 'none'],
      'description': 'what happens to the sound',
    },
    'format': {
      'type': 'string',
      'default': 'source',
      'enum': ['source', 'editing'],
      'description': 'codec of the result',
    },
    ..._network,
  }),
  _action('video.frames', 'Gives pictures of a video.', const {
    'input': _input,
    'output': _output,
    'start_s': {'type': 'number', 'default': 0, 'description': 'time of the first picture'},
    'fps': {'type': 'number', 'description': 'pictures per second'},
    'width': {'type': 'integer', 'description': 'width of the pictures'},
    'height': {'type': 'integer', 'description': 'height of the pictures'},
  }),
];

final lists = {
  'device.list': [
    {'id': '0', 'name': 'AMD Radeon 780M', 'uuid': 'a', 'driver': 'AMD 26.10.1', 'kernels': 'matrix 16x16x16'},
    {'id': '1', 'name': 'NVIDIA GeForce GTX 750', 'uuid': 'b', 'driver': 'NVIDIA 590.44', 'kernels': 'plain'},
  ],
  'model.list': [
    {
      'id': 'rife-4.25-lite-enhanced',
      'name': 'RIFE 4.25 lite enhanced',
      'description': 'The usual one.',
      'descriptions': {'en-US': 'The usual one.', 'zh-CN': '常用的。'},
      'tags': ['recommended'],
      'date': '2026-12-22',
      'unfinished': false,
      'state': 'built_in',
      'removable': false,
      'levels': _levels,
      'file': '/m/enhanced.gguf',
      'size_mb': 11.2,
    },
    {
      'id': 'rife-other',
      'name': 'Other',
      'description': 'In training.',
      'date': '2026-12-22',
      'unfinished': true,
      'state': 'installed',
      'removable': true,
      'levels': _levels,
      'file': '/u/other.gguf',
      'size_mb': 11.2,
    },
  ],
};

final _levels = [
  {
    'lines': 1080,
    'all': ['360/3', '480/3', '720/3', '720/4', 'all/4'],
    'automatic': ['360/3', '480/3', '720/3', '720/4'],
    'smooth': '360/3',
    'balanced': '720/3',
    'quality': '720/4',
  },
  for (final lines in [1440, 2160])
    {
      'lines': lines,
      'all': ['480/3', '720/3', '1080/3', '1080/4', 'all/4'],
      'automatic': ['480/3', '720/3', '1080/3', '1080/4'],
      'smooth': '480/3',
      'balanced': '720/3',
      'quality': '1080/4',
    },
];

/// What `device.presets` finds: times like those of a Radeon 780M, at 1440p and 4K in the order of the search. [slowdown]: of the GPU; 2 and more make 720/3 the
/// quality of 1080p. onProcessor: it computed in place of a GPU. brief: with `extent=brief`. leftOut: levels like `2160 1080/4` that were not timed. p99: ms of such levels.
Map<String, Object> presets({
  double cpuMs = 0.8,
  bool settled = true,
  double slowdown = 1,
  bool brief = false,
  Set<String> leftOut = const {},
  Map<String, double> p99 = const {},
  bool onProcessor = false,
}) {
  Map<String, Object> size(int lines, Map<String, double> times) => presetsBy({
    'lines': lines,
    'items': [
      for (final MapEntry(key: level, value: usual) in times.entries)
        if (!leftOut.contains('$lines $level'))
          if (p99['$lines $level'] ?? usual case final ms)
            {'level': level, 'gpu_mean_ms': ms * 0.7 * slowdown, 'gpu_p99_ms': ms * slowdown},
    ],
  });
  return {
    if (!brief) 'cpu_mean_ms': cpuMs,
    'settled': settled,
    'device': onProcessor ? processor['name']! : 'AMD Radeon 780M',
    'processor': onProcessor,
    if (!onProcessor)
      'rates': {'read_gb_s': 86.0 / slowdown, 'fp16_tflops': 4.79 / slowdown, 'megahertz': 2252 / slowdown},
    'sizes': [
      size(1080, {'360/3': 2.6, '480/3': 3.1, '720/3': 5.2, '720/4': 9.5}),
      if (!brief) ...[
        size(1440, {'1080/4': 18.7, '720/3': 6.6, '1080/3': 10.5, '480/3': 4.4}),
        size(2160, {'1080/4': 24.5, '720/3': 7.9, '1080/3': 14.5, '480/3': 6.7}),
      ],
    ],
  };
}

/// A size with the presets that its times lead to (the rule of src/core/levels.h).
Map<String, Object> presetsBy(Map<String, Object?> size) {
  final items = [...(size['items']! as List).cast<Map<String, Object?>>()]
    ..sort((a, b) => (a['gpu_p99_ms']! as num).compareTo(b['gpu_p99_ms']! as num));
  final first = size['lines'] == 1080 ? '360/3' : '480/3';
  final fastest = items.any((item) => item['level'] == first) ? items.first['level']! : first;
  return {
    'lines': size['lines']!,
    'items': size['items']!,
    'presets': [
      for (final (fps, limit) in const [(60, 1000 / 48), (120, 1000 / 96)])
        () {
          Object best(double share) =>
              items.where((item) => (item['gpu_p99_ms']! as num) <= share * limit).lastOrNull?['level'] ?? fastest;
          return {
            'fps': fps,
            'smooth': fastest,
            'balanced': best(0.45),
            'quality': best(0.6),
            'keeps_up': items.isEmpty || (items.first['gpu_p99_ms']! as num) <= limit,
          };
        }(),
    ],
  };
}

/// All kernels of the presets, as the progress of `device.presets` says it.
const compiled = {
  '360/3': [34, 34],
  '720/3': [35, 35],
  '720/4': [39, 39],
};

/// The `sizes` of that progress have this one when the first [count] presets of 1080p are known.
Map<String, Object> known(int count, {double slowdown = 1}) {
  final {'items': List<Object?> items, 'presets': List<Object?> found, 'lines': lines} =
      (presets(slowdown: slowdown)['sizes']! as List).first as Map;
  const names = ['smooth', 'balanced', 'quality'];
  return {
    'lines': lines as Object,
    'items': items.take(count == 1 ? 1 : count + 1).toList(),
    'presets': without({'presets': found}, names.skip(count).toSet()),
  };
}

/// The presets of a [size] but for these [names].
List<Map<String, Object?>> without(Map<String, Object> size, Set<String> names) => [
  for (final one in (size['presets']! as List).cast<Map<String, Object?>>())
    {...one}..removeWhere((name, _) => names.contains(name)),
];

/// What `model.list which=all` adds: one that can be downloaded and one for a later program.
const offered = [
  {
    'id': 'new',
    'name': 'New',
    'description': 'Sharper.',
    'descriptions': {'en-US': 'Sharper.', 'zh-CN': '更清晰。'},
    'tags': <String>[],
    'date': '2027-01-01',
    'unfinished': false,
    'state': 'available',
    'size_mb': 12.0,
  },
  {
    'id': 'later',
    'name': 'Later',
    'description': 'Larger.',
    'date': '2027-02-01',
    'unfinished': false,
    'state': 'needs_newer_program',
    'needs_version': '0.2.0',
    'size_mb': 30.0,
  },
];

Map<String, Object> _feature(String id, String technical, String use, {String value = '', bool present = true}) => {
  'id': id,
  'name': id,
  'technical': technical,
  'value': value,
  'present': present,
  'use': use,
};

/// The one of `device.list` on a computer without a GPU, and what `device.describe` says of it.
const processor = {'id': 'cpu', 'name': 'Ryzen 7', 'uuid': 'cpu', 'driver': 'none', 'kernels': 'avx2'};
Map<String, Object> _processor() => {
  ...processor,
  'kind': 'cpu',
  'vulkan': '',
  'memory_gb': 32,
  'runs': true,
  'features': [_feature('avx2', 'AVX2, FMA, F16C', 'needed'), _feature('cores', '', 'used', value: '8')],
};

/// `device.describe`: a GPU with matrix units, and an old one that the engine refuses.
Map<String, Object> describe(String device) => device == 'cpu' ? _processor() : _gpu(device);
Map<String, Object> _gpu(String device) => {
  ...lists['device.list']![int.parse(device)],
  if (device == '0') ...{
    'kind': 'integrated',
    'vulkan': '1.4.335',
    'memory_gb': 7.93,
    'runs': true,
    'features': [
      _feature('fp16', 'shaderFloat16', 'used'),
      _feature('fp16_storage', 'storageBuffer16BitAccess', 'needed'),
      _feature('matrix', 'VK_KHR_cooperative_matrix, fp16', 'used', value: '16x16x16'),
      _feature('matrix_int8', 'VK_KHR_cooperative_matrix, int8', 'on_request', value: '16x16x16'),
      _feature('cubic', 'VK_EXT_filter_cubic', 'not_used', present: false),
      _feature('on_chip', 'VK_QCOM_tile_memory_heap', 'not_used', present: false),
      _feature('subgroups', 'subgroup size', 'used', value: '32 to 64'),
      _feature('timestamps', 'timestampPeriod', 'needed', value: '10 ns'),
    ],
  } else ...{
    'kind': 'discrete',
    'vulkan': '1.4.303',
    'memory_gb': 2,
    'runs': false,
    'missing': 'the driver has no storageBuffer16BitAccess',
    'features': [
      _feature('fp16', 'shaderFloat16', 'not_used', present: false),
      _feature('fp16_storage', 'storageBuffer16BitAccess', 'needed', present: false),
      _feature('matrix', 'VK_KHR_cooperative_matrix, fp16', 'not_used', present: false),
    ],
  },
};

/// `device.rates` of the first GPU, as measured on one.
const rates = {
  'read_gb_s': 86.0,
  'write_gb_s': 64.3,
  'copy_gb_s': 63.4,
  'fp16_tflops': 4.79,
  'fp32_tflops': 2.45,
  'matrix_tflops': 12.8,
  'matrix_int8_tops': 12.2,
  'gsamples_s': 74.5,
  'megahertz': 2252,
};
