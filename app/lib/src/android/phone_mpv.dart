import 'dart:io';

import 'package:path/path.dart' as p;

import '../desktop/folders.dart';

/// How mpv differs on a phone from the one on the desktop.
abstract final class PhoneMpv {
  /// The surface asks the screen for 60 Hz (FilmView.kt), so that is what the frames are timed for.
  static Map<String, String> settingsFor(Folders folders) => {
    'gpu-context': 'android',
    'opengl-es': 'yes',
    // The buffers of the decoder go to the network and to the screen as they are. It has few of them, so nothing is decoded ahead
    'hwdec': 'mediacodec',
    'vd-queue-enable': 'no',
    'ao': 'aaudio,audiotrack',
    'display-fps-override': '60',
    // An address of Android has no folder around it
    'autocreate-playlist': 'no',
    'sub-auto': 'no',
    'sub-fonts-dir': fonts(folders),
    'sub-font': 'Noto Sans CJK SC',
    'demuxer-max-bytes': '64MiB',
    'demuxer-max-back-bytes': '16MiB',
  };

  /// Android has no list of its fonts that libass knows, and it reads every file of a folder: these cover Latin, Cyrillic, Greek, Chinese,
  /// Japanese and Korean.
  static const _fonts = ['NotoSansCJK-Regular.ttc', 'Roboto-Regular.ttf'];
  static String fonts(Folders folders) {
    final folder = Directory(p.join(folders.cache, 'fonts'))..createSync(recursive: true);
    for (final name in _fonts) {
      final font = p.join('/system/fonts', name), link = Link(p.join(folder.path, name));
      if (File(font).existsSync() && !link.existsSync()) link.createSync(font);
    }
    return folder.path;
  }

  /// A film has 24 to 30 frames per second, for which an Adreno at this clock is fast enough: it takes a quarter to a third less power than at its
  /// highest one (docs/android.md). The speed test runs at the same.
  static const megahertz = 700;
}
