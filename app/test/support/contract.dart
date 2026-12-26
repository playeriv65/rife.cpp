// What `rife actions` and the lists return, for the stand-ins of the program (docs/cli.md).

const _input = {'type': 'string', 'description': 'video file'};
const _output = {'type': 'string', 'description': 'file to write'};
const _network = {
  'model': {'type': 'string', 'default': '4.25.lite-exits', 'values_from': 'model.list', 'description': 'network'},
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
    'model': {'type': 'string', 'default': '4.25.lite-exits', 'values_from': 'model.list', 'description': 'network'},
    'device': _device,
    'extent': {
      'type': 'string',
      'default': 'all',
      'enum': ['all', 'brief'],
      'description': 'how much',
    },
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
      'id': '4.25.lite-exits',
      'name': 'RIFE 4.25 lite',
      'description': 'The usual one.',
      'descriptions': {'en-US': 'The usual one.', 'zh-CN': '常用的。'},
      'tags': ['recommended'],
      'date': '2026-12-22',
      'unfinished': false,
      'state': 'built_in',
      'removable': false,
      'levels': _levels,
      'file': '/m/exits.gguf',
      'size_mb': 11.2,
    },
    {
      'id': 'nightly',
      'name': 'RIFE nightly',
      'description': 'In training.',
      'date': '2026-12-22',
      'unfinished': true,
      'state': 'installed',
      'removable': true,
      'levels': _levels,
      'file': '/u/nightly.gguf',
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

/// What `device.presets` finds: at 4K 1080/4 has not enough time, at 1080p every level that was timed has. [slowdown]: of the GPU; 1.7 and more make 720/3 the
/// quality of 1080p. brief: with `extent=brief`. leftOut: levels like `2160 1080/4` that were not timed.
Map<String, Object> presets({
  double cpuMs = 0.8,
  double slowdown = 1,
  bool brief = false,
  Set<String> leftOut = const {},
}) {
  Map<String, Object> size(int lines, Map<String, double> p99, List<List<String>> presets) => {
    'lines': lines,
    'items': [
      for (final MapEntry(key: level, value: ms) in p99.entries)
        if (!leftOut.contains('$lines $level'))
          {'level': level, 'gpu_mean_ms': ms * 0.7 * slowdown, 'gpu_p99_ms': ms * slowdown},
    ],
    'presets': [
      for (final (i, [smooth, balanced, quality]) in presets.indexed)
        {'fps': 60 * (i + 1), 'smooth': smooth, 'balanced': balanced, 'quality': quality, 'keeps_up': slowdown < 6},
    ],
  };
  final slow = slowdown > 1.6;
  return {
    if (!brief) 'cpu_mean_ms': cpuMs,
    'rates': {'read_gb_s': 86.0 / slowdown, 'fp16_tflops': 4.79 / slowdown, 'megahertz': 2252 / slowdown},
    'sizes': [
      size(
        1080,
        {'360/3': 2.6, '480/3': 3.1, '720/3': 5.2, '720/4': 7.9},
        [
          ['360/3', slow ? '360/3' : '720/3', slow ? '720/3' : '720/4'],
          ['360/3', slow ? '360/3' : '480/3', slow ? '480/3' : '720/3'],
        ],
      ),
      if (!brief) ...[
        size(
          1440,
          {'1080/4': 14.5, '720/3': 6.4, '1080/3': 9.0, '480/3': 5.5},
          [
            ['480/3', '480/3', '1080/3'],
            ['480/3', '480/3', '480/3'],
          ],
        ),
        size(
          2160,
          {'1080/4': 22.5, '720/3': 9.8, '1080/3': 13.1, '480/3': 8.1},
          [
            ['480/3', '480/3', '720/3'],
            ['480/3', '480/3', '480/3'],
          ],
        ),
      ],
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

/// `device.describe`: a GPU with matrix units, and an old one that the engine refuses.
Map<String, Object> describe(String device) => {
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
