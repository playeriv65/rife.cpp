import 'dart:async';

import 'package:flutter/services.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/ports/store.dart';
import 'package:rife_panel/src/ports/video_area.dart';

/// A player without a program. The test says what it reports, with [status].
class MemoryPlayer implements Player {
  final List<({String address, Duration start})> opened = [];
  final List<KeyEvent> keys = [];
  final List<PointerEvent> pointers = [];
  int starts = 0;

  /// What it was told about new frames, and the texts it was to show.
  final List<Quality?> smoothed = [];
  final List<String> said = [];
  bool paused = false;

  /// Why it does not start.
  PlayerException? broken;
  StreamController<PlayerStatus>? status;

  @override
  Future<Stream<PlayerStatus>> start(int window) async {
    if (broken case final broken?) throw broken;
    starts++;
    return (status = StreamController(sync: true)).stream;
  }

  @override
  Future<void> open(String address, {Duration start = Duration.zero}) async {
    opened.add((address: address, start: start));
    status!.add(PlayerStatus(address: address, position: start));
  }

  @override
  Future<void> smooth(Quality? best) async => smoothed.add(best);
  @override
  Future<void> say(String text) async => said.add(text);
  @override
  Future<void> pause() async => paused = true;
  @override
  Future<void> quit() async => unawaited(status?.close());

  void crash() {
    status!.addError(const PlayerException('ended', 'exit status 1'));
    unawaited(status!.close());
  }

  @override
  void pointer(PointerEvent event, double pixelRatio) => pointers.add(event);
  @override
  void key(KeyEvent event) => keys.add(event);
}

/// Keeps where the picture would be.
class MemoryVideoArea implements VideoArea {
  int? window = 1;
  Rect? shownAt;
  bool fullScreen = false;

  @override
  Future<int?> create() async => window;
  @override
  Future<void> place(Rect? place) async => shownAt = place;
  @override
  Future<void> setFullScreen(bool on) async => fullScreen = on;
}

class MemoryStore implements Store {
  Json values;
  MemoryStore([this.values = const {}]);

  @override
  Future<Json> read() async => {...values};
  @override
  Future<void> write(Json values) async => this.values = values;
}
