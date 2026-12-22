// What `rife actions` and the lists return, for the stand-ins of the program (docs/cli.md).

const _input = {'type': 'string', 'description': 'video file'};
const _output = {'type': 'string', 'description': 'file to write'};
const _network = {
  'model': {'type': 'string', 'default': '4.25.lite-exits', 'values_from': 'model.list', 'description': 'network'},
  'quality': {
    'type': 'string',
    'default': 'best',
    'enum': ['fastest', 'fast', 'balanced', 'high', 'best'],
    'description': 'how much of the network is computed',
  },
  'device': {'type': 'string', 'default': '0', 'values_from': 'device.list', 'description': 'GPU'},
};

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
  _action('model.list', 'Lists the models.', const {}, writes: false),
  _action('codec.list', 'Lists the codecs this computer encodes.', const {}, writes: false),
  _action('video.probe', 'Describes a video.', const {'input': _input}, writes: false),
  _action('video.interpolate', 'Raises the frame rate of a video with new frames.', const {
    'input': _input,
    'output': _output,
    'fps': {
      'type': 'string',
      'default': '60',
      'examples': ['60', '2x', '4x'],
      'description': 'frames per second or a multiple',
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
    ..._network,
  }),
  _action('video.compress', 'Encodes a video again.', const {
    'input': _input,
    'output': _output,
    'codec': {'type': 'string', 'default': 'h264', 'values_from': 'codec.list', 'description': 'codec'},
    'quality': {
      'type': 'string',
      'default': 'medium',
      'enum': ['high', 'medium', 'low'],
      'description': 'quality of the picture',
    },
    'size_mb': {
      'type': 'number',
      'examples': [10, 25, 100],
      'description': 'largest size of the file',
    },
  }),
  _action('video.cut', 'Keeps a part of a video.', const {
    'input': _input,
    'output': _output,
    'start_s': {'type': 'number', 'default': 0, 'description': 'first moment that is kept'},
    'end_s': {'type': 'number', 'description': 'first moment after the part'},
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

const lists = {
  'device.list': [
    {'id': '0', 'name': 'AMD Radeon 780M'},
    {'id': '1', 'name': 'NVIDIA GeForce RTX 4060'},
  ],
  'model.list': [
    {'id': '4.25.lite-exits', 'name': '4.25.lite with early exits', 'date': '2026-12-22', 'unfinished': false},
    {'id': 'nightly', 'name': 'nightly-20261222', 'date': '2026-12-22', 'unfinished': true},
  ],
  'codec.list': [
    {'id': 'h264', 'name': 'H.264', 'encoder': 'h264_amf', 'hardware': true},
    {'id': 'hevc', 'name': 'HEVC', 'encoder': 'hevc_amf', 'hardware': true},
    {'id': 'av1', 'name': 'AV1', 'encoder': 'av1_amf', 'hardware': true},
  ],
};
