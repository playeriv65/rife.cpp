import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'src/android/licenses.dart';
import 'src/android/mpv_library.dart';
import 'src/android/phone.dart';
import 'src/android/phone_files.dart';
import 'src/android/phone_rife.dart';
import 'src/desktop/desktop_files.dart';
import 'src/desktop/file_store.dart';
import 'src/desktop/folders.dart';
import 'src/desktop/mpv_host.dart';
import 'src/desktop/mpv_player.dart';
import 'src/desktop/native_window.dart';
import 'src/desktop/process_rife.dart';
import 'src/state/preferences.dart';
import 'src/ui/app.dart';

/// [arguments]: a video to play.
Future<Widget> start(List<String> arguments) => Platform.isAndroid ? _onPhone() : _onDesktop(arguments.firstOrNull);

/// The page of the browser extension in the store; empty until it is there.
const _extension = String.fromEnvironment('EXTENSION_STORE');

String? _demo(Folders folders) => File(folders.demo).existsSync() ? folders.demo : null;

Future<Widget> _onDesktop(String? video) async {
  final folders = Folders.find();
  return PanelApp(
    rife: ProcessRife.of(folders),
    files: DesktopFiles(),
    player: MpvPlayer(MpvProcess(folders), folders),
    window: NativeWindow(),
    preferences: await Preferences.load(FileStore.of(folders)),
    video: video,
    demo: _demo(folders),
    setsUpPlayers: Platform.isWindows,
    onExtension: _extension.isEmpty ? null : () => Process.start('explorer.exe', [_extension]),
  );
}

Future<Widget> _onPhone() async {
  final phone = await Phone.find();
  final folders = phone.folders;
  LicenseRegistry.addLicense(() => licensesOf(folders));
  final mpv = MpvLibrary(
    folders,
    library: 'libmpv_host.so',
    settings: MpvLibrary.settingsFor(folders),
    certificates: phone.certificates,
    nameOf: phone.nameOf,
    screen: phone.screen,
  );
  return PanelApp(
    rife: PhoneRife(ProcessRife('${phone.libraries}/librife_program.so', environment: folders.environment), phone),
    files: PhoneFiles(phone),
    player: MpvPlayer(mpv, folders),
    window: NativeWindow(pictureBelow: true),
    preferences: await Preferences.load(FileStore.of(folders)),
    handheld: phone,
    video: await phone.opened,
    demo: _demo(folders),
  );
}
