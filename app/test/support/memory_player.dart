import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:rife_panel/src/model/act.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/ports/store.dart';
import 'package:rife_panel/src/ports/app_window.dart';

/// A player without a program. The test says what it reports, with [status].
class MemoryPlayer implements Player {
  @override
  Set<Act> acts = Act.values.toSet();
  @override
  Set<Setting> settings = Setting.values.toSet();
  final List<({String address, Duration? start})> opened = [];

  /// Whether the last one plays again and again.
  bool loops = false;

  /// Whether it has a file as soon as it was asked for it.
  bool fast = true;

  /// How long the last one will be, if it is still being written.
  Duration? grows;
  final List<String> keys = [];

  /// The commands of mpv, in their order.
  final List<List<Object?>> commands = [];

  /// What a command is answered with, by its name.
  final Map<String, Object?> answers = {};

  /// What `get_property` is answered with.
  Map<String, Object?> properties = {};

  /// The picture that is shown, as a file.
  Uint8List? still;

  /// What lies on the picture now.
  final Map<int, Drawing> laid = {};

  /// Where pictures of the video were asked for.
  final List<Duration> glances = [];
  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  int starts = 0;
  String? language;

  /// What it was told about new frames; null: to make none.
  final List<({Screen screen, String model, int? fps})?> smoothed = [];
  final List<String?> limits = [];
  double gap = 0;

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
  Future<void> open(String address, {Duration? start, bool loop = false, Duration? grows}) async {
    loops = loop;
    this.grows = grows;
    opened.add((address: address, start: start));
    if (fast) status!.add(PlayerStatus(address: address, position: start ?? Duration.zero));
  }

  @override
  Future<void> smooth(Screen screen, {required String model, int? fps}) async =>
      smoothed.add((screen: screen, model: model, fps: fps));
  @override
  Future<void> unsmooth() async => smoothed.add(null);
  @override
  Future<void> limit(String? level, {double gap = 0}) async {
    limits.add(level);
    this.gap = gap;
  }

  @override
  Future<Object?> command(List<Object?> command) async {
    if (command case ['get_property', final String name]) return properties[name];
    commands.add(command);
    return answers[command.first];
  }

  @override
  Future<void> lay(int layer, Drawing? drawing) async => drawing == null ? laid.remove(layer) : laid[layer] = drawing;
  @override
  Future<Uint8List?> picture() async => still;
  @override
  Future<Uint8List?> glance(Duration at) async {
    glances.add(at);
    return null;
  }

  /// What videos in other windows take of the GPU.
  double others = 0;
  @override
  Future<double> othersBusy() async => others;

  @override
  Future<void> quit() async => unawaited(status?.close());

  void crash() {
    status!.addError(const PlayerException('ended', 'exit status 1'));
    unawaited(status!.close());
  }

  @override
  Future<void> key(String name) async => keys.add(name);
}

/// Keeps what was asked of the window.
class MemoryWindow implements AppWindow {
  @override
  bool pictureBelow = false;
  int? picture = 1;
  Rect? shownAt;
  bool fullScreen = false;
  bool dark = false;
  String title = '';

  /// Width over height of the small window that it is.
  double? small;
  bool onTop = false;
  Uint8List? copied;
  final dragged = StreamController<Drag>.broadcast(sync: true);
  final turned = StreamController<bool>.broadcast(sync: true);

  @override
  Stream<Drag> get drags => dragged.stream;
  @override
  Stream<bool> get fullScreens => turned.stream;
  @override
  Future<int?> createPicture() async => picture;
  @override
  Future<void> placePicture(Rect? place) async => shownAt = place;
  @override
  Future<void> setFullScreen(bool on) async => fullScreen = on;
  @override
  Future<void> setSmall(double? ratio) async => small = ratio;
  @override
  Future<void> setOnTop(bool on) async => onTop = on;
  @override
  Future<bool> copyPicture(Uint8List picture) async {
    copied = picture;
    return true;
  }

  @override
  Future<void> drag() async {}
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
