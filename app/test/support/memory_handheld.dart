import 'dart:async';

import 'package:rife_panel/src/ports/handheld.dart';

/// A phone without a phone.
class MemoryHandheld implements Handheld {
  final films = StreamController<String>.broadcast();
  final calls = StreamController<void>.broadcast();
  final larger = StreamController<void>.broadcast(), smaller = StreamController<void>.broadcast();

  /// Whether the window may become small by itself.
  bool? shrinks;
  double loud = 0.5;
  double? bright;

  /// Every change of whether a film plays.
  final List<bool> played = [];

  /// Width and height of the films, as they are seen.
  final List<(int, int)> sizes = [];

  Future<void> close() => [films.close(), calls.close(), larger.close(), smaller.close()].wait;

  @override
  Stream<String> get handed => films.stream;
  @override
  Stream<void> get interruptions => calls.stream;
  @override
  Stream<void> get enlarged => larger.stream;
  @override
  Stream<void> get shrunk => smaller.stream;
  @override
  Future<void> smallAtHome(bool on) async => shrinks = on;
  @override
  Future<void> playing(bool on) async => played.add(on);
  @override
  Future<void> filmIs(int width, int height) async => sizes.add((width, height));
  @override
  Future<double> get volume async => loud;
  @override
  Future<void> setVolume(double volume) async => loud = volume;
  @override
  Future<double?> get brightness async => bright;
  @override
  Future<void> setBrightness(double? brightness) async => bright = brightness;
}
