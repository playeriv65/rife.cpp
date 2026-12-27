import 'dart:typed_data';
import 'dart:ui';

/// What the user does to the window with the mouse.
enum Drag { none, move, size }

/// Our window. A part of it can be left to another program, which shows its picture there: mouse, keys and dropped files go through it to Flutter.
abstract interface class AppWindow {
  /// Whether that part lies below what Flutter draws, which leaves a hole there, and not above it.
  bool get pictureBelow;

  /// Makes that part and returns what the other program knows it by, or null where no program can show its picture in the
  /// window of another one.
  Future<int?> createPicture();

  /// Shows it at [place], in logical pixels, or hides it.
  Future<void> placePicture(Rect? place);

  /// Every change of what the user drags; nothing where the system does not say it.
  Stream<Drag> get drags;

  /// Tells when a person makes the window cover the whole screen, or ends it, by a button or menu of the system; nothing where there is none.
  Stream<bool> get fullScreens;

  /// Whether the window covers the whole screen.
  Future<void> setFullScreen(bool on);

  /// Makes the window a small one without a frame in the corner of the screen, above all others, for a picture whose width over height is
  /// [ratio]; null: as it was before.
  Future<void> setSmall(double? ratio);

  /// Keeps the window above all others, in the size that it has. A window that was small has to be told again.
  Future<void> setOnTop(bool on);

  /// Puts the picture of a JPEG on the clipboard; false if the system did not take it.
  Future<bool> copyPicture(Uint8List picture);

  /// The mouse button is down: from now on the window follows the mouse until it is up.
  Future<void> drag();

  Future<void> setTitle(String title);

  /// Whether its title bar is dark; otherwise it is as the system has it.
  Future<void> setDark(bool on);
}
