import 'package:flutter/services.dart';

/// The names of mpv for keys that write nothing.
final _names = {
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

/// What mpv calls the key of [event] with those that are held beside it, as in its input.conf: `Ctrl+LEFT`; null for a key without a name.
String? keyName(KeyEvent event) {
  final HardwareKeyboard(:isControlPressed, :isAltPressed, :isMetaPressed, :isShiftPressed) = HardwareKeyboard.instance;
  final label = event.logicalKey.keyLabel;
  final special = _names[event.logicalKey];
  // With Ctrl or Alt nothing is written, and mpv calls the key by its small letter
  final written = isControlPressed || isAltPressed ? label.toLowerCase() : event.character;
  final key =
      special ??
      switch (written) {
        '#' => 'SHARP',
        final text? when text.length == 1 => text,
        _ => null,
      };
  if (key == null) return null;
  return [
    if (isControlPressed) 'Ctrl+',
    if (isAltPressed) 'Alt+',
    if (isMetaPressed) 'Meta+',
    if (isShiftPressed && (special != null || isControlPressed || isAltPressed)) 'Shift+',
    key,
  ].join();
}

/// The same for people: `Ctrl + ←`.
String keyText(String name) {
  const symbols = {
    'LEFT': '←',
    'RIGHT': '→',
    'UP': '↑',
    'DOWN': '↓',
    'SPACE': 'Space',
    'BS': 'Backspace',
    'ESC': 'Esc',
    'PGUP': 'Page Up',
    'PGDWN': 'Page Down',
    'TAB': 'Tab',
    'SHARP': '#',
  };
  final [...held, last] = name == '+' || name.endsWith('++')
      ? [...name.split('+').where((e) => e != ''), '+']
      : name.split('+');
  return [...held, symbols[last] ?? last].join(' + ');
}
