import 'dart:async';

import 'package:flutter/services.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/ports/store.dart';
import 'package:rife_panel/src/ports/app_window.dart';

/// A player without a program. The test says what it reports, with [status].
class MemoryPlayer implements Player {
  final List<({String address, Duration start})> opened = [];
  final List<KeyEvent> keys = [];
  final List<PointerEvent> pointers = [];
  int starts = 0;

  /// What it was told about new frames, and the texts it was to show.
  final List<Quality?> smoothed = [];
  int fps = 0;
  final List<String> said = [];
  bool paused = false;

  /// Why it does not start.
  PlayerException? broken;
  StreamController<PlayerStatus>? status;

  @override
  Future<Stream<PlayerStatus>> start(int picture) async {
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
  Future<void> smooth(Quality? best, {int fps = 60}) async {
    smoothed.add(best);
    this.fps = fps;
  }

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

/// Keeps what was asked of the window.
class MemoryWindow implements AppWindow {
  int? picture = 1;
  Rect? shownAt;
  bool fullScreen = false;
  bool dark = false;
  String title = '';

  @override
  Future<int?> createPicture() async => picture;
  @override
  Future<void> placePicture(Rect? place) async => shownAt = place;
  @override
  Future<void> setFullScreen(bool on) async => fullScreen = on;
  @override
  Future<void> setTitle(String title) async => this.title = title;
  @override
  Future<void> setDark(bool on) async => dark = on;
}

class MemoryStore implements Store {
  Json values;
  MemoryStore([this.values = const {}]);

  @override
  Future<Json> read() async => {...values};
  @override
  Future<void> write(Json values) async => this.values = values;
}
