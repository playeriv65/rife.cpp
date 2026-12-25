/// The parts of mpv that speak of pictures, sound and drivers. All others may speak of the film: its address, its tags, its site.
const _machines = {
  ...{'rife', 'user_filter_wrapper', 'vapoursynth', 'vf', 'vo', 'vd', 'ao', 'af', 'ad', 'hwdec', 'libplacebo'},
  ...{'vaapi', 'vdpau', 'cuda', 'nvdec', 'd3d11va', 'dxva2', 'mediacodec', 'vulkan'},
  ...{'ffmpeg/video', 'ffmpeg/audio', 'autoconvert', 'swscale', 'autoselect'},
};

bool _isMachine(String prefix) =>
    _machines.contains(prefix.split('/').first) || _machines.contains(prefix.split('/').take(2).join('/'));

/// What mpv's part [prefix] says, for the log; null if there is nothing to keep.
String? mpvLine(String prefix, String level, String text) => switch (level) {
  _ when _isMachine(prefix) => '[$prefix] $text',
  'warn' || 'error' || 'fatal' => '[$prefix] (about the film, left out)',
  _ => null,
};

final _line = RegExp(r'^\s*\[([a-z][\w/.-]*)\] ?(.*)$', multiLine: true);

/// The same for lines as mpv prints them.
String mpvOutput(String text) => text.replaceAllMapped(_line, (match) => mpvLine(match[1]!, 'warn', match[2]!)!);
