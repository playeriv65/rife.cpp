/// What a phone or a tablet has and a computer does not, or leaves to mpv.
abstract interface class Handheld {
  /// Films that other apps hand over while this one runs, by "Open with" or "Share".
  Stream<String> get handed;

  /// A call, another player, or headphones that were pulled out.
  Stream<void> get interruptions;

  /// The small window became the whole screen again, or was closed.
  Stream<void> get enlarged;

  /// The system has made the window small, because the user has left it.
  Stream<void> get shrunk;

  /// Whether that may happen: only while a film or a video of a page plays.
  Future<void> smallAtHome(bool on);

  /// While a film plays the screen stays on, and other players are asked to be quiet.
  Future<void> playing(bool on);

  /// Width and height of the film, as it is seen: its surface needs no more pixels than that.
  Future<void> filmIs(int width, int height);

  /// Of everything that the phone plays, 0 to 1.
  Future<double> get volume;
  Future<void> setVolume(double volume);

  /// Of our window, 0 to 1; null: as the phone has it.
  Future<double?> get brightness;
  Future<void> setBrightness(double? brightness);
}
