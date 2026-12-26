import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../model/act.dart';
import '../model/media.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';

/// Why a player ended or did not play: a stable code and what the program said.
class PlayerException implements Exception {
  /// `program_missing`, `no_window` (see [AppWindow.createPicture]), `ended` (the program stopped by itself), `unplayable`, `untrusted` (the site of a link has a wrong certificate),
  /// `not_smooth` (the video plays, but nothing makes new frames), `no_model` (the same, for want of a network), `not_ready` (they did not begin in time);
  /// in a browser also `unknown_format` (it does not know the file's format), `not_a_video` (a link to something else), and the video plays without new frames for
  /// `no_webgpu` or `not_readable` (the site of a link does not let pages read it).
  final String code;
  final String message;
  const PlayerException(this.code, this.message);

  @override
  String toString() => '$code: $message';
}

/// A picture to lay over that of the video: its corner and size in physical pixels, and its rows of blue, green, red and alpha, the colours
/// multiplied with alpha.
typedef Drawing = ({Offset at, int width, int height, Uint8List pixels});

/// A program that plays videos in a part of our window: mpv, whose commands and properties are the way to everything that it can do.
abstract interface class Player {
  /// What it can do and can be set to. The rest is not shown.
  Set<Act> get acts;
  Set<Setting> get settings;

  /// What [compare] can show.
  List<RightHalf> get halves;

  /// Starts the program with its picture in [picture], a part of our window, and its texts in [language], a code like `en`. When it takes commands this returns a stream
  /// with its status after every change. The stream reports `unplayable`, `untrusted`, `not_smooth` and the like as errors and goes on; it ends with
  /// the program, after the error `ended` if the program stopped by itself.
  Future<Stream<PlayerStatus>> start(int picture, String language);

  /// Where it plays now, several times a second and at once after a jump.
  ValueListenable<Duration> get position;

  /// Plays a file or a link, again and again with [loop]. Without a [start] it goes on where the file was left.
  Future<void> open(String address, {Duration? start, bool loop = false});

  /// Runs a command of mpv (https://mpv.io/manual/stable/#list-of-input-commands) without a message of its own on the picture; returns its
  /// answer, which most do not have.
  Future<Object?> command(List<Object?> command);

  /// What mpv does for one of its keys, by the names of its input.conf: `Ctrl+LEFT`.
  Future<void> key(String name);

  /// Lays [drawing] over the picture, or takes away the one there with this [layer]; higher ones cover lower ones. Up to 63.
  Future<void> lay(int layer, Drawing? drawing);

  /// The picture that is shown now with its subtitles, in the size of the video, as the bytes of a JPEG; null if there is none.
  Future<Uint8List?> picture();

  /// The picture of the open file nearest to [at] that is quick to get, as the bytes of a small JPEG; null where there is none.
  Future<Uint8List?> glance(Duration at);

  /// Puts new frames between those of the video, so that every one is shown equally long on [screen] and nothing is made
  /// larger than it. [model] is the file of the network. [fps] is how many are shown in a second, by default the number near 60 that suits the screen.
  Future<void> smooth(Screen screen, {required String model, int? fps});

  /// Shows the video as it is.
  Future<void> unsmooth();

  /// How good the new frames may be from now on: `max-720/4` is this level or a faster one, whatever the GPU keeps up with, and `720/4` this one alone; a preset is
  /// that of the network. null makes none, and the frames of the video are repeated. [gap] is the rest that the GPU gets
  /// after every 1.5 ms of work for them, as a share of that time: others draw sooner, new frames take longer.
  Future<void> limit(String? level, {double gap});

  /// Shows new frames in the left half only and [right] in the other one, with a line between them; null: new frames everywhere.
  Future<void> compare(RightHalf? right);

  /// Share of its time that the GPU needs for the new frames of videos that this program plays in other windows.
  Future<double> othersBusy();

  Future<void> quit();
}
