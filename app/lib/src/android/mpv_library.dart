import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../desktop/folders.dart';
import '../desktop/mpv_host.dart';
import '../desktop/new_frames.dart';
import '../model/player_status.dart';
import '../ports/player.dart';

typedef _Start = Pointer<Utf8> Function(Pointer<Pointer<Utf8>>, int, Pointer<NativeFunction<Void Function(Int)>>);

/// mpv in this process: android/native/mpv_host.c, which also gives it the surface of the film whenever there is one.
class MpvLibrary implements MpvHost {
  final Folders _folders;

  /// The file of mpv_host.c.
  final String library;

  /// What differs from our settings for the desktop, before everything else is set.
  final Map<String, String> settings;
  @override
  final Screen? screen;
  final Future<String?> Function(String address) _nameOf;

  /// The file with the certificate authorities that https is checked with.
  final Future<String> certificates;
  MpvLibrary(
    this._folders, {
    required this.library,
    required this.settings,
    required this.certificates,
    required this._nameOf,
    this.screen,
  });

  /// Of a phone. The surface asks the screen for 60 Hz (FilmView.kt), so that is what the frames are timed for.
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

  @override
  String address(String name) => p.join(_folders.cache, name);

  /// Everything that mpv is started with, in this order.
  Future<Map<String, String>> all(Map<String, String> options) async => {
    'config-dir': p.join(_folders.program, 'player', 'settings'),
    'include': p.join(_folders.program, 'player', 'settings', 'mpv.conf'),
    'tls-ca-file': await certificates,
    ...settings,
    ...options,
  };

  @override
  Future<({Future<String> ended})> start(Map<String, String> options, int picture) async {
    final host = DynamicLibrary.open(library);
    final start = host
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Pointer<Utf8>>, Int, Pointer<NativeFunction<Void Function(Int)>>),
          _Start
        >('kit_mpv_start');
    final given = [
      for (final MapEntry(:key, :value) in (await all(options)).entries) ...[key, value],
    ];
    final ended = Completer<String>();
    late final NativeCallable<Void Function(Int)> callback;
    callback = NativeCallable.listener((int _) {
      callback.close();
      ended.complete('');
    });
    final wrong = using((arena) {
      final strings = arena<Pointer<Utf8>>(given.length);
      for (final (i, text) in given.indexed) {
        strings[i] = text.toNativeUtf8(allocator: arena);
      }
      final wrong = start(strings, given.length, callback.nativeFunction);
      if (wrong == nullptr) return null;
      final text = wrong.toDartString();
      host.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('kit_free')(wrong);
      return text;
    });
    if (wrong != null) {
      callback.close();
      throw PlayerException('program_missing', wrong);
    }
    return (ended: ended.future);
  }

  /// A film has 24 to 30 frames per second, for which an Adreno at this clock is fast enough: it takes a quarter to a third less power than at its
  /// highest one (docs/android.md). The speed test runs at the same.
  static const megahertz = 700;

  @override
  NewFrames newFrames(String files) =>
      RifeFilter(library: 'librife-kit.so', cache: _folders.kernels, megahertz: megahertz);

  @override
  Future<String?> titleOf(String address) async => address.startsWith('content://') ? await _nameOf(address) : null;

  @override
  String? get secondProgram => null;
}
