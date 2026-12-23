import 'package:flutter/widgets.dart';

import 'src/desktop/desktop_files.dart';
import 'src/desktop/mpv_player.dart';
import 'src/desktop/process_rife.dart';
import 'src/desktop/window_video_area.dart';
import 'src/ui/app.dart';

/// [arguments]: a video to play.
void main(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    PanelApp(
      rife: ProcessRife.find(),
      files: DesktopFiles(),
      player: MpvPlayer.find(),
      area: WindowVideoArea(),
      video: arguments.firstOrNull,
    ),
  );
}
