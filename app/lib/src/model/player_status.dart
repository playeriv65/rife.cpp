import 'dart:math' as math;

import 'media.dart';
import 'smoothing.dart';

/// A screen, in physical pixels. What is 0 is not known.
class Screen {
  final int width;
  final int height;

  /// How often it shows a picture in a second.
  final double rate;
  const Screen({this.width = 0, this.height = 0, this.rate = 0});

  /// Lines, or columns if they are fewer, of a video that is made smaller where the screen is smaller than it.
  int linesOf(int videoWidth, int videoHeight) {
    final scale = width > 0 && height > 0 && videoWidth > 0
        ? math.min(1, math.min(width / videoWidth, height / videoHeight))
        : 1;
    return (math.min(videoWidth, videoHeight) * scale).round();
  }

  @override
  bool operator ==(Object other) =>
      other is Screen && width == other.width && height == other.height && rate == other.rate;
  @override
  int get hashCode => Object.hash(width, height, rate);
}

/// What happens to the frame rate of the video that plays.
enum Motion {
  /// No video is open, or it ended with an error.
  nothing,

  /// The video is not open yet.
  opening,

  /// There is nothing but sound.
  noPicture,
  off,

  /// The first new frames are still to come.
  preparing,
  smooth,

  /// New frames are made, and too few of them reach the screen.
  slow,

  /// The video has enough frames of its own.
  enough,

  /// Nothing makes new frames.
  failed,
}

/// What a player says about itself.
class PlayerStatus {
  /// File or link that is open.
  final String? address;
  final String title;
  final bool paused;

  /// Whether it stands at the end of the video.
  final bool ended;
  final bool fullScreen;
  final Duration position;
  final Duration duration;

  /// Of the pictures; 0 where there is only sound.
  final int width;
  final int height;

  /// Whether they are shown with a quarter turn, by the file or by the user: a film that was made with a phone held upright.
  final bool turned;

  /// Frames per second of the video, and after the filters.
  final double sourceFps;
  final double fps;

  /// Where the player's window is.
  final Screen screen;

  /// While new frames are made.
  final Smoothing? smoothing;

  /// Whether the video has so many frames that none are added.
  final bool enough;

  /// Frames that reached the screen in the last second of playback; null after a jump or a pause.
  final double? shown;

  /// Whether what is missing says something of the level; not while the browser still compiles others.
  final bool settled;

  /// Pictures per second that came too late because the page had no turn, and because the GPU still worked on others; null where nobody tells it.
  final ({double page, double gpu})? lateBecause;

  /// How far the picture is behind the video, and whether a thread of its own draws it; null where nobody tells it.
  final ({double ms, bool ownThread})? behind;

  final Media media;

  /// Milliseconds that a new frame may take so that all of them are made.
  double? get allowedMs => newFps > 0 ? 1000 / newFps : null;

  /// How many frames are new in a second: from 24 to 60 all that are shown but one of every two of the video.
  double get newFps => smoothing == null ? 0 : math.max(0, fps - sourceFps / 2);

  /// Share of its time that the GPU needs for all new frames; more than 1 if there are too many for it.
  double get busy => (smoothing?.meanMs ?? 0) / 1000 * newFps;

  /// Share of the frames that did not come, or repeat another one because there was no time for a new one.
  double get missed => fps > 0 ? (1 - seen / fps).clamp(0, 1) : 0;

  /// Share of the frames that did not reach the screen, for whatever reason: decoding, new frames or drawing too slow.
  double get late => switch (shown) {
    final shown? when fps > 0 => (1 - shown / fps).clamp(0, 1),
    _ => 0,
  };

  /// Frames in a second that differ from the one before, as the viewer sees them. A new frame that was left out repeats
  /// another.
  double get seen => math.max(0, (shown ?? fps) - (smoothing?.leftOut ?? 0) / Smoothing.seconds);

  /// Whether so many frames per second would each be shown equally long on this screen, and every frame of the video among
  /// them.
  bool suits(int rate) {
    bool whole(double times) => times > 0.99 && (times - times.round()).abs() < 0.01;
    return sourceFps > 0 && whole(screen.rate / rate) && whole(rate / sourceFps);
  }

  bool get playing => address != null && !paused && !ended;

  /// The same, with what the plugin said before.
  PlayerStatus withSmoothing(Smoothing? smoothing) => PlayerStatus(
    address: address,
    title: title,
    paused: paused,
    ended: ended,
    fullScreen: fullScreen,
    position: position,
    duration: duration,
    width: width,
    height: height,
    turned: turned,
    sourceFps: sourceFps,
    fps: fps,
    screen: screen,
    smoothing: smoothing,
    enough: enough,
    shown: shown,
    settled: settled,
    lateBecause: lateBecause,
    behind: behind,
    media: media,
  );

  const PlayerStatus({
    this.address,
    this.title = '',
    this.paused = false,
    this.ended = false,
    this.fullScreen = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.turned = false,
    this.sourceFps = 0,
    this.fps = 0,
    this.screen = const Screen(),
    this.smoothing,
    this.enough = false,
    this.shown,
    this.settled = true,
    this.lateBecause,
    this.behind,
    this.media = const Media(),
  });
}
