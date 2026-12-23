// The page "This device" with a stand-in for the program and nothing else, as a web page would have it (docs/plan.md):
//   flutter build web -t test/support/device_page_alone.dart

import 'package:flutter/material.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/store.dart';
import 'package:rife_panel/src/state/devices.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/theme.dart';

import 'memory_rife.dart';

class _Forgets implements Store {
  @override
  Future<Json> read() async => {};
  @override
  Future<void> write(Json values) async {}
}

Future<void> main() async {
  final rife = MemoryRife(), preferences = await Preferences.load(_Forgets());
  final devices = Devices(rife, preferences, Models(rife, preferences, () {}));
  runApp(
    MaterialApp(
      theme: panelTheme(Brightness.light),
      darkTheme: panelTheme(Brightness.dark),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: DevicePage(devices: devices)),
    ),
  );
}
