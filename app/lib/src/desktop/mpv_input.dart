import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'mpv_connection.dart';

/// Hands mouse and keys on to mpv, which then acts as in a window of its own: its input.conf and the controls on its
/// picture decide what they do.
class MpvInput {
  final MpvConnection _mpv;
  MpvInput(this._mpv);

  static const _buttons = {
    kPrimaryButton: 'MBTN_LEFT',
    kSecondaryButton: 'MBTN_RIGHT',
    kMiddleMouseButton: 'MBTN_MID',
    kBackMouseButton: 'MBTN_BACK',
    kForwardMouseButton: 'MBTN_FORWARD',
  };

  /// The names of mpv for keys that write nothing.
  static final _keys = {
    LogicalKeyboardKey.enter: 'ENTER',
    LogicalKeyboardKey.tab: 'TAB',
    LogicalKeyboardKey.backspace: 'BS',
    LogicalKeyboardKey.delete: 'DEL',
    LogicalKeyboardKey.insert: 'INS',
    LogicalKeyboardKey.home: 'HOME',
    LogicalKeyboardKey.end: 'END',
    LogicalKeyboardKey.pageUp: 'PGUP',
    LogicalKeyboardKey.pageDown: 'PGDWN',
    LogicalKeyboardKey.escape: 'ESC',
    LogicalKeyboardKey.space: 'SPACE',
    LogicalKeyboardKey.arrowLeft: 'LEFT',
    LogicalKeyboardKey.arrowRight: 'RIGHT',
    LogicalKeyboardKey.arrowUp: 'UP',
    LogicalKeyboardKey.arrowDown: 'DOWN',
    LogicalKeyboardKey.numpadEnter: 'KP_ENTER',
    LogicalKeyboardKey.mediaPlayPause: 'PLAYPAUSE',
    LogicalKeyboardKey.mediaPlay: 'PLAY',
    LogicalKeyboardKey.mediaPause: 'PAUSE',
    LogicalKeyboardKey.mediaStop: 'STOP',
    LogicalKeyboardKey.mediaTrackNext: 'NEXT',
    LogicalKeyboardKey.mediaTrackPrevious: 'PREV',
    for (final (i, key) in const [
      LogicalKeyboardKey.f1,
      LogicalKeyboardKey.f2,
      LogicalKeyboardKey.f3,
      LogicalKeyboardKey.f4,
      LogicalKeyboardKey.f5,
      LogicalKeyboardKey.f6,
      LogicalKeyboardKey.f7,
      LogicalKeyboardKey.f8,
      LogicalKeyboardKey.f9,
      LogicalKeyboardKey.f10,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.f12,
    ].indexed)
      key: 'F${i + 1}',
  };

  int _down = 0;
  Offset? _next;
  bool _moving = false;

  void pointer(PointerEvent event, double pixelRatio) {
    final position = event is PointerExitEvent ? const Offset(-1, -1) : event.localPosition * pixelRatio;
    if (event.buttons == _down) {
      _move(position);
    } else {
      // In order: a button acts at the position that mpv knows
      _next = null;
      _point(position);
      for (final MapEntry(key: button, value: name) in _buttons.entries) {
        if ((event.buttons ^ _down) & button == 0) continue;
        _mpv.command([event.buttons & button != 0 ? 'keydown' : 'keyup', name]);
      }
      _down = event.buttons;
    }
    if (event is PointerScrollEvent) {
      final PointerScrollEvent(scrollDelta: Offset(:dx, :dy)) = event;
      if (dy != 0) _mpv.command(['keypress', dy > 0 ? 'WHEEL_DOWN' : 'WHEEL_UP']);
      if (dx != 0) _mpv.command(['keypress', dx > 0 ? 'WHEEL_RIGHT' : 'WHEEL_LEFT']);
    }
  }

  Future<void> _point(Offset at) => _mpv.command(['mouse', at.dx.floor(), at.dy.floor()]);

  /// A mouse reports up to a thousand positions per second; mpv gets the latest one when it has taken the one before.
  Future<void> _move(Offset position) async {
    _next = position;
    if (_moving) return;
    _moving = true;
    for (var at = _next; at != null; at = _next) {
      _next = null;
      await _point(at);
    }
    _moving = false;
  }

  void key(KeyEvent event) {
    if (event is KeyUpEvent) return;
    final HardwareKeyboard(:isControlPressed, :isAltPressed, :isMetaPressed, :isShiftPressed) =
        HardwareKeyboard.instance;
    final label = event.logicalKey.keyLabel;
    final special = _keys[event.logicalKey];
    // With Ctrl or Alt nothing is written, and mpv calls the key by its small letter
    final written = isControlPressed || isAltPressed ? label.toLowerCase() : event.character;
    final key =
        special ??
        switch (written) {
          '#' => 'SHARP',
          final text? when text.length == 1 => text,
          _ => null,
        };
    if (key == null) return;
    _mpv.command([
      'keypress',
      [
        if (isControlPressed) 'Ctrl+',
        if (isAltPressed) 'Alt+',
        if (isMetaPressed) 'Meta+',
        if (isShiftPressed && (special != null || isControlPressed || isAltPressed)) 'Shift+',
        key,
      ].join(),
    ]);
  }
}
