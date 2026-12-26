// The page "This device" with a stand-in for the program, to look at it with any GPU:
//   flutter build web -t test/support/device_page_alone.dart

import 'package:flutter/material.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import 'memory_player.dart';
import 'memory_rife.dart';
import 'pinned_files.dart';

Future<void> main() async => runApp(
  PanelApp(
    rife: MemoryRife(),
    files: PinnedFiles(),
    player: MemoryPlayer(),
    window: MemoryWindow(),
    preferences: await Preferences.load(MemoryStore()),
  ),
);
