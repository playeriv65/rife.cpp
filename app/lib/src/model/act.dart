/// What can be done to the video that plays. The keys have mpv's names and, where mpv has the function, its own keys; every function
/// is on the screen as well, on the bars, in a panel, or in the menu of the right mouse button.
enum Act {
  playPause(['SPACE', 'p', 'PLAYPAUSE'], command: ['cycle', 'pause']),
  back(['LEFT'], command: ['seek', -5], held: true, shows: Shows.controls),
  forward(['RIGHT'], command: ['seek', 5], held: true, shows: Shows.controls),
  backLittle(['Shift+LEFT'], command: ['seek', -1, 'relative+exact'], held: true, shows: Shows.controls),
  forwardLittle(['Shift+RIGHT'], command: ['seek', 1, 'relative+exact'], held: true, shows: Shows.controls),
  backFar(['DOWN'], command: ['seek', -60], held: true, shows: Shows.controls),
  forwardFar(['UP'], command: ['seek', 60], held: true, shows: Shows.controls),
  frameBack([','], command: ['frame-back-step'], held: true, shows: Shows.controls),
  frameForward(['.'], command: ['frame-step'], held: true, shows: Shows.controls),
  previousFile(['<', 'PREV']),
  nextFile(['>', 'NEXT']),
  previousChapter(['PGDWN'], command: ['add', 'chapter', -1], shows: Shows.controls),
  nextChapter(['PGUP'], command: ['add', 'chapter', 1], shows: Shows.controls),
  slower(['['], command: ['multiply', 'speed', 1 / 1.1], held: true, shows: Shows.speed),
  faster([']'], command: ['multiply', 'speed', 1.1], held: true, shows: Shows.speed),
  halfSpeed(['{'], command: ['multiply', 'speed', 0.5], shows: Shows.speed),
  doubleSpeed(['}'], command: ['multiply', 'speed', 2], shows: Shows.speed),
  normalSpeed(['BS'], command: ['set_property', 'speed', 1], shows: Shows.speed),
  repeat(['L'], command: ['cycle-values', 'loop-file', 'inf', 'no'], shows: Shows.repeat),
  section(['l'], command: ['ab-loop'], shows: Shows.section),
  sectionStart([], shows: Shows.section),
  sectionEnd([], shows: Shows.section),
  sectionOff([], shows: Shows.section),
  quieter(['9', '/'], command: ['add', 'volume', -2], held: true, shows: Shows.volume),
  louder(['0', '*'], command: ['add', 'volume', 2], held: true, shows: Shows.volume),
  mute(['m'], command: ['cycle', 'mute'], shows: Shows.volume),
  soundTrack(['SHARP'], command: ['cycle', 'audio'], shows: Shows.soundTrack),
  soundEarlier(['Ctrl+-'], command: ['add', 'audio-delay', -0.1], held: true, shows: Shows.soundDelay),
  soundLater(['Ctrl++', 'Ctrl+='], command: ['add', 'audio-delay', 0.1], held: true, shows: Shows.soundDelay),
  subtitles(['j'], command: ['cycle', 'sub'], shows: Shows.subtitles),
  subtitlesShown(['v'], command: ['cycle', 'sub-visibility'], shows: Shows.subtitles),
  subtitlesEarlier(['z'], command: ['add', 'sub-delay', -0.1], held: true, shows: Shows.subtitleDelay),
  subtitlesLater(['Z', 'x'], command: ['add', 'sub-delay', 0.1], held: true, shows: Shows.subtitleDelay),
  subtitlesSmaller(['F'], command: ['add', 'sub-scale', -0.1], held: true, shows: Shows.subtitleSize),
  subtitlesLarger(['G'], command: ['add', 'sub-scale', 0.1], held: true, shows: Shows.subtitleSize),
  subtitlesHigher(['r'], held: true, shows: Shows.subtitlePlace),
  subtitlesLower(['R', 't'], held: true, shows: Shows.subtitlePlace),
  aspect(
    ['A'],
    command: [
      'cycle-values', 'video-aspect-override', '16:9', '4:3', '2.35:1', 'no', //
    ],
    shows: Shows.aspect,
  ),
  fill(['w'], command: ['cycle-values', 'panscan', '1', '0'], shows: Shows.fill),
  screenshot(['s']),
  screenshotFilm(['S']),
  copyPicture(['Ctrl+c']),
  fullScreen(['f', 'ENTER'], command: ['cycle', 'fullscreen']),

  /// Closes what is open over the picture, one thing after the other, then leaves full screen or the small window.
  leave(['ESC']),
  smallWindow(['Ctrl+p']),
  onTop(['T'], shows: Shows.onTop),
  smooth(['TAB']),
  compare(['c']),
  performance(['i']),
  showKeys(['?', 'F1']),
  details(['I']),
  open(['Ctrl+o']),
  paste(['Ctrl+v']),
  showFile(['Ctrl+Shift+o']),
  close(['q', 'Q', 'STOP', 'Ctrl+w']);

  final List<String> keys;

  /// The command of mpv that does it; null: this program does.
  final List<Object>? command;

  /// Whether it goes on while the key is held.
  final bool held;

  /// What tells on the picture that it was done.
  final Shows? shows;
  const Act(this.keys, {this.command, this.held = false, this.shows});

  static final Map<String, Act> _byKey = {
    for (final act in values)
      for (final key in act.keys) key: act,
  };
  static Act? of(String key) => _byKey[key];
}

/// What is shown for a moment after a key.
enum Shows {
  controls,
  volume,
  speed,
  repeat,
  section,
  soundTrack,
  soundDelay,
  subtitles,
  subtitleDelay,
  subtitleSize,
  subtitlePlace,
  aspect,
  fill,
  smooth,
  compare,
  onTop,

  /// The file of a picture that was saved.
  saved,

  /// Whether the picture went to the clipboard.
  copied,
}
