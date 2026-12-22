import 'package:flutter/widgets.dart';

import 'src/desktop/desktop_files.dart';
import 'src/desktop/process_rife.dart';
import 'src/ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(PanelApp(rife: ProcessRife.find(), files: DesktopFiles()));
}
