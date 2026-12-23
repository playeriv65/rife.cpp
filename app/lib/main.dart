import 'package:flutter/widgets.dart';

import 'src/desktop/desktop_files.dart';
import 'src/desktop/file_store.dart';
import 'src/desktop/mpv_player.dart';
import 'src/desktop/process_rife.dart';
import 'src/desktop/window_video_area.dart';
import 'src/state/preferences.dart';
import 'src/ui/app.dart';

/// [arguments]: a video to play.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    PanelApp(
      rife: ProcessRife.find(),
      files: DesktopFiles(),
      player: MpvPlayer.find(),
      area: WindowVideoArea(),
      preferences: await Preferences.load(FileStore.find()),
      video: arguments.firstOrNull,
    ),
  );
}
