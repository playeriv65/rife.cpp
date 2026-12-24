import 'package:flutter/widgets.dart';

import 'start_native.dart' if (dart.library.js_interop) 'start_web.dart';

/// [arguments]: a video to play.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await start(arguments));
}
