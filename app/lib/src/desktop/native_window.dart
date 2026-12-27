import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../ports/app_window.dart';

/// The window of the runner: `app_window.*` in linux/runner and windows/runner, `AppWindow.swift` in macos/Runner.
class NativeWindow implements AppWindow {
  @override
  final bool pictureBelow;
  static const _channel = MethodChannel('app_window');
  final _drags = StreamController<Drag>.broadcast();
  final _fullScreens = StreamController<bool>.broadcast();
  final _handed = StreamController<String>.broadcast();

  /// [onEnding]: the system shuts down and ends this program; the runner for Windows tells it.
  NativeWindow({this.pictureBelow = false, void Function()? onEnding}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'ending') onEnding?.call();
      if (call.method == 'dragged') _drags.add(Drag.values.byName(call.arguments as String));
      if (call.method == 'fullScreen') _fullScreens.add(call.arguments as bool);
      if (call.method == 'handed') _handed.add(call.arguments as String);
    });
  }

  @override
  Stream<Drag> get drags => _drags.stream;

  @override
  Stream<bool> get fullScreens => _fullScreens.stream;

  /// Films that macOS hands over while this program runs; [firstHanded]: with which it was started.
  Stream<String> get handed => _handed.stream;
  Future<String?> firstHanded() => _channel.invokeMethod('handed');

  @override
  Future<int?> createPicture() => _channel.invokeMethod('createPicture');

  @override
  Future<void> placePicture(Rect? place) async {
    if (place == null) return _channel.invokeMethod('hidePicture');
    // Edges are rounded and not sizes, so that nothing shows between the picture and what is beside it.
    final [left, top, right, bottom] = [
      for (final edge in [place.left, place.top, place.right, place.bottom]) edge.round(),
    ];
    await _channel.invokeMethod('placePicture', [left, top, right - left, bottom - top]);
  }

  @override
  Future<void> setFullScreen(bool on) => _channel.invokeMethod('setFullScreen', on);
  @override
  Future<void> setSmall(double? ratio) => _channel.invokeMethod('setSmall', ratio);
  @override
  Future<void> setOnTop(bool on) => _channel.invokeMethod('setOnTop', on);

  @override
  Future<bool> copyPicture(Uint8List picture) async {
    final codec = await ui.instantiateImageCodec(picture);
    final image = (await codec.getNextFrame()).image;
    final ui.Image(:width, :height) = image;
    final pixels = await image.toByteData();
    image.dispose();
    codec.dispose();
    return await _channel.invokeMethod<bool>('copyPicture', [width, height, pixels!.buffer.asUint8List()]) ?? false;
  }

  @override
  Future<void> drag() => _channel.invokeMethod('drag');
  @override
  Future<void> setTitle(String title) => _channel.invokeMethod('setTitle', title);
  @override
  Future<void> setDark(bool on) => _channel.invokeMethod('setDark', on);
}
