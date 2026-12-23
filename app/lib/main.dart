import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'src/desktop/desktop_files.dart';
import 'src/desktop/file_store.dart';
import 'src/desktop/folders.dart';
import 'src/desktop/mpv_player.dart';
import 'src/desktop/process_rife.dart';
import 'src/desktop/native_window.dart';
import 'src/state/preferences.dart';
import 'src/ui/app.dart';

/// [arguments]: a video to play.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final folders = Folders.find();
  final demo = p.join(folders.program, 'demo', 'tears-of-steel.mp4');
  runApp(
    PanelApp(
      rife: ProcessRife.of(folders),
      files: DesktopFiles(),
      player: MpvPlayer(folders),
      window: NativeWindow(),
      preferences: await Preferences.load(FileStore.of(folders)),
      video: arguments.firstOrNull,
      demo: File(demo).existsSync() ? demo : null,
    ),
  );
}
