import 'package:flutter/services.dart';

import '../model/player_status.dart';

/// Why a player ended or did not play: a stable code and what the program said.
class PlayerException implements Exception {
  /// `program_missing`, `ended` (the program stopped by itself) or `unplayable`.
  final String code;
  final String message;
  const PlayerException(this.code, this.message);

  @override
  String toString() => '$code: $message';
}

/// A program that plays videos in a [VideoArea]. Its controls are part of its picture, so it gets the mouse and the keys.
abstract interface class Player {
  /// Starts the program with the picture in the area [window]. When it takes commands this returns a stream with its status
  /// after every change. The stream reports a video that cannot be played as an error and goes on; it ends with the
  /// program, after an error if the program stopped by itself.
  Future<Stream<PlayerStatus>> start(int window);

  /// Plays a file or a link.
  Future<void> open(String address, {Duration start = Duration.zero});

  Future<void> quit();

  /// A mouse event over the picture; [pixelRatio] is the number of physical pixels in one of its pixels.
  void pointer(PointerEvent event, double pixelRatio);
  void key(KeyEvent event);
}
