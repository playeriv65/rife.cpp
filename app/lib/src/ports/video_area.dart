import 'dart:ui';

/// The part of our window in which another program shows its picture. It covers what Flutter draws there; mouse, keys and
/// dropped files go through it to Flutter.
abstract interface class VideoArea {
  /// What the other program knows it by, or null where no program can show its picture in the window of another one.
  Future<int?> create();

  /// Shows it at [place], in logical pixels, or hides it.
  Future<void> place(Rect? place);

  /// Whether our window covers the whole screen.
  Future<void> setFullScreen(bool on);
}
