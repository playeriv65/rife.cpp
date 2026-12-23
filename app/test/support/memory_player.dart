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

  /// Whether the last one plays again and again.
  bool loops = false;
  final List<KeyEvent> keys = [];
  final List<PointerEvent> pointers = [];
  int starts = 0;
  String? language;

  /// What it was told about new frames; null: to make none.
  final List<({Screen screen, String model, int? fps})?> smoothed = [];
  final List<Quality?> limits = [];
  final List<RightHalf?> compared = [];
  double gap = 0;

  /// The texts it was to show.
  final List<String> said = [];
  bool paused = false;

  /// Why it does not start.
  PlayerException? broken;
  StreamController<PlayerStatus>? status;

  @override
  Future<Stream<PlayerStatus>> start(int picture, String language) async {
    this.language = language;
    if (broken case final broken?) throw broken;
    starts++;
    return (status = StreamController(sync: true)).stream;
  }

  @override
  Future<void> open(String address, {Duration start = Duration.zero, bool loop = false}) async {
    loops = loop;
    opened.add((address: address, start: start));
    status!.add(PlayerStatus(address: address, position: start));
  }

  @override
  Future<void> smooth(Screen screen, {required String model, int? fps}) async =>
      smoothed.add((screen: screen, model: model, fps: fps));
  @override
  Future<void> unsmooth() async => smoothed.add(null);
  @override
  Future<void> limit(Quality? best, {double gap = 0}) async {
    limits.add(best);
    this.gap = gap;
  }

  @override
  Future<void> compare(RightHalf? right) async => compared.add(right);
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
  final dragged = StreamController<Drag>.broadcast(sync: true);

  @override
  Stream<Drag> get drags => dragged.stream;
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
