import 'package:flutter/services.dart';

import '../ports/video_area.dart';

/// A native window, made by `video_area.*` in linux/runner and windows/runner.
class WindowVideoArea implements VideoArea {
  static const _channel = MethodChannel('video_area');

  @override
  Future<int?> create() => _channel.invokeMethod('create');

  @override
  Future<void> place(Rect? place) async {
    if (place == null) return _channel.invokeMethod('hide');
    // Edges are rounded and not sizes, so that nothing shows between the area and what is beside it.
    final [left, top, right, bottom] = [
      for (final edge in [place.left, place.top, place.right, place.bottom]) edge.round(),
    ];
    await _channel.invokeMethod('place', [left, top, right - left, bottom - top]);
  }

  @override
  Future<void> setFullScreen(bool on) => _channel.invokeMethod('setFullScreen', on);
}
