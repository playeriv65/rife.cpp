import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/act.dart';
import '../model/media.dart';
import '../model/player_status.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'playback.dart';

/// What can be open beside the picture, one at a time.
enum Panel { smooth, sound, subtitles, speed, chapters, picture, files, keys, more }

/// The controls on the picture: when they show, what is open, and what they and the keys do.
class Controls extends ChangeNotifier {
  final Playback playback;
  Player get _player => playback.player;
  Media get media => playback.status.media;

  static const _rest = Duration(milliseconds: 2500);
  static const _moment = Duration(milliseconds: 1400);

  Controls(this.playback) {
    playback.addListener(_changed);
  }

  bool _awake = false;
  bool _held = false;
  Timer? _sleep;

  /// Whether the bars show: after a movement of the mouse, and as long as it is on them or a panel is open; always where there is only sound.
  bool get shown => playback.motion == Motion.noPicture || _awake || _held || _panel != null || _dragged != null;

  void wake() {
    _sleep?.cancel();
    _sleep = Timer(_rest, () {
      _awake = false;
      _place();
      notifyListeners();
    });
    if (_awake) return;
    _awake = true;
    _place();
    notifyListeners();
  }

  /// The mouse is on something that shall not disappear under it.
  set held(bool on) {
    if (on == _held) return;
    _held = on;
    on ? notifyListeners() : wake();
  }

  /// Another page takes the place of the picture.
  void leave() {
    outside = null;
    aside = 0;
    _panel = null;
    sleep();
  }

  /// The mouse has left the picture.
  void sleep() {
    _held = false;
    _sleep?.cancel();
    _awake = false;
    _place();
    notifyListeners();
  }

  Panel? _panel;
  Panel? get panel => _panel;

  /// Opens [panel], or closes it if it is open; null closes any.
  void toggle(Panel? panel) {
    _panel = panel == _panel ? null : panel;
    wake();
    _place();
    notifyListeners();
  }

  /// The display of how the new frames do stays while the controls come and go.
  bool _performance = false;
  bool get performance => _performance;
  void togglePerformance() {
    _performance = !_performance;
    notifyListeners();
  }

  Shows? _shows;
  Timer? _over;

  /// What was changed a moment ago.
  Shows? get shows => _shows;

  /// The name of the picture that was saved last; null: it could not be saved.
  String? saved;

  void show(Shows what) {
    _over?.cancel();
    if (what == Shows.controls) return wake();
    _shows = what;
    _over = Timer(_moment, () {
      _shows = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Settings on their way to the player: a slider says them faster than it takes them, so only the latest one is kept.
  final Map<Setting, Object> _wanted = {};
  final Set<Setting> _sending = {};

  Future<void> set(Setting setting, Object value) async {
    if (setting == Setting.subtitlePlace) {
      _subtitlePlace = (value as num).clamp(0, 100).toDouble();
      _place();
      return notifyListeners();
    }
    _wanted[setting] = value;
    if (!_sending.add(setting)) return;
    for (var next = _wanted.remove(setting); next != null; next = _wanted.remove(setting)) {
      await _player.command(['set_property', setting.property, next]);
    }
    _sending.remove(setting);
  }

  /// Where the user wants the subtitles; while the bar shows they are above it.
  double _subtitlePlace = 100;
  double get subtitlePlace => _subtitlePlace;
  double? _placed;

  /// The share of the picture that the bar covers.
  double _covered = 0;
  set covered(double share) {
    _covered = share;
    _place();
  }

  /// The share of the width beside the picture that an open panel has for itself.
  double _aside = 0;
  set aside(double share) {
    if (share == _aside) return;
    _aside = share;
    _player.command(['set_property', 'video-margin-ratio-right', share]);
    // Else the subtitles are in the middle of the whole window, half behind the panel
    _player.command(['set_property', 'sub-use-margins', share == 0]);
    _place();
  }

  void _place() {
    if (playback.status.address == null) return;
    // Beside a panel the picture is smaller, and its lower edge is above the bar
    final covered = shown && _aside == 0 && media.subtitles.any((track) => track.selected);
    final free = covered ? 100 * (1 - _covered) : 100.0;
    final place = _subtitlePlace < free ? _subtitlePlace : free;
    if (place == (_placed ?? 100)) return;
    _placed = place;
    _player.command(['set_property', Setting.subtitlePlace.property, place]);
  }

  /// Louder than the film was mixed, up to 150%.
  bool get boosts => media.loudest > 100;
  set boosts(bool on) {
    playback.boost = on;
    if (!on && media.volume > 100) set(Setting.volume, 100);
    set(Setting.loudest, on ? 150 : 100);
  }

  void wheel(bool up) => act(up ? Act.louder : Act.quieter);

  /// The place that the mouse holds on the bar.
  Duration? _dragged;
  Duration? get dragged => _dragged;
  Duration? _next;
  bool _jumping = false;
  bool _moved = false;

  /// The first press goes to the key frame before, which is quick; a movement goes to the exact place.
  void drag(Duration to) {
    if (_dragged == to) return;
    _moved = _dragged != null;
    _dragged = _next = to;
    notifyListeners();
    _jump();
  }

  Future<void> _jump() async {
    if (_jumping) return;
    _jumping = true;
    for (var to = _next; to != null; to = _next) {
      _next = null;
      await jump(to, exact: _moved);
    }
    _jumping = false;
  }

  void drop() {
    _dragged = null;
    wake();
    notifyListeners();
  }

  Future<void> jump(Duration to, {bool exact = true}) =>
      _player.command(['seek', to.asSeconds, 'absolute+${exact ? 'exact' : 'keyframes'}']);

  /// The key of mpv that was pressed; [again]: because it is held.
  void key(String name, {bool again = false}) {
    final known = Act.of(name);
    if (known == null) {
      _player.key(name);
    } else if (!again || known.held) {
      act(known);
    }
  }

  /// What only the page can do: dialogs and the clipboard.
  void Function(Act act)? outside;

  Future<void> act(Act act) async {
    switch (act) {
      case Act.playPause when playback.status.ended:
        await jump(Duration.zero);
        await _player.command(['set_property', 'pause', false]);
      case Act.previousFile:
        await playback.step(-1);
      case Act.nextFile:
        await playback.step(1);
      case Act.subtitlesHigher:
        await set(Setting.subtitlePlace, _subtitlePlace - 1);
      case Act.subtitlesLower:
        await set(Setting.subtitlePlace, _subtitlePlace + 1);
      case Act.screenshot || Act.screenshotFilm:
        final answer = await _player.command(['screenshot', act == Act.screenshot ? 'subtitles' : 'video']);
        saved = answer is Map ? answer['filename'] as String? : null;
        show(Shows.saved);
      case Act.leave:
        if (_panel != null) {
          toggle(null);
        } else if (playback.small) {
          playback.small = false;
        } else {
          await _player.command(['set_property', 'fullscreen', false]);
        }
      case Act.fullScreen:
        playback.small = false;
        await _player.command(act.command!);
      case Act.smallWindow:
        playback.small = !playback.small;
      case Act.smooth:
        playback.smooth = !playback.smooth;
        show(Shows.smooth);
      case Act.compare:
        playback.compareNext();
        show(Shows.compare);
      case Act.performance:
        togglePerformance();
      case Act.showKeys:
        toggle(Panel.keys);
      case Act.close:
        toggle(null);
        await playback.close();
      case Act.open || Act.paste:
        outside?.call(act);
      case Act(:final command?):
        await _player.command(command);
      case _:
    }
    if (act.shows case final shows?) show(shows);
  }

  String? _address;
  void _changed() {
    final address = playback.error == null ? playback.status.address : null;
    if (address != _address) {
      _address = address;
      _placed = null;
      if (address != null) wake();
    }
    _place();
    notifyListeners();
  }

  @override
  void dispose() {
    playback.removeListener(_changed);
    _sleep?.cancel();
    _over?.cancel();
    super.dispose();
  }
}
