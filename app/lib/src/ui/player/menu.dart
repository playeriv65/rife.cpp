import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../../model/media.dart';
import '../../ports/files.dart';
import '../../state/controls.dart';
import '../labels.dart';
import 'key_names.dart';
import 'on_picture.dart';
import 'panels.dart';
import 'parts.dart';

/// A line of the menu: an action, or with [more] a list of them that opens beside it.
class _Line {
  final String name;
  final String keys;

  /// Whether it is something that is on now.
  final bool on;
  final VoidCallback? onTap;
  final List<_Line> more;
  const _Line(this.name, {this.keys = '', this.on = false, this.onTap, this.more = const []});
}

/// The menu of the right mouse button, in the order of the classic players (VLC, MPC-HC, mpv): playback, what repeats, tracks, window, picture,
/// file. It repeats common things that have buttons too; a list goes one level deep, and what has a slider opens its panel.
///
/// It fills the picture, and only its lists take the mouse.
class PictureMenu extends StatefulWidget {
  final Controls controls;
  final Offset at;
  final Pick pick;
  const PictureMenu({super.key, required this.controls, required this.at, required this.pick});

  @override
  State<PictureMenu> createState() => _PictureMenuState();
}

class _PictureMenuState extends State<PictureMenu> {
  static const _width = 252.0, _line = 29.0, _gap = 9.0, _edge = 5.0;
  final _scroll = ScrollController();

  /// The line whose list is open.
  int? _open;

  /// Until a list opens under the mouse: on its way to the list that is open it passes other lines.
  Timer? _rest;

  @override
  void dispose() {
    _rest?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  List<List<_Line>> _groups(L10n l10n) {
    final controls = widget.controls;
    final playback = controls.playback;
    final media = controls.media;
    _Line act(Act act, String name, {bool on = false, String? keys}) =>
        _Line(name, keys: keys ?? act.keys.firstOrNull ?? '', on: on, onTap: () => controls.act(act));
    _Line set(Setting setting, Object value, String name, {bool on = false}) =>
        _Line(name, on: on, onTap: () => controls.set(setting, value));
    _Line adjust(Panel panel) => _Line(l10n.adjust, onTap: () => controls.toggle(panel));
    final can = controls.can;
    final sounds = playback.player.settings.contains(Setting.soundTrack);
    // One key does the three steps of a section in turn
    final step = Act.section.keys.first;
    final (from, to) = (media.sectionStart != null, media.sectionEnd != null);
    return [
      [
        act(Act.playPause, playback.status.playing ? l10n.pause : l10n.play),
        if (media.entries.length > 1) ...[act(Act.previousFile, l10n.previousVideo), act(Act.nextFile, l10n.nextVideo)],
        _Line(
          l10n.speed,
          more: [
            for (final speed in speeds)
              set(Setting.speed, speed, l10n.times(shortNumber(speed)), on: (speed - media.speed).abs() < 0.001),
            adjust(Panel.speed),
          ],
        ),
        _Line(
          l10n.repeat,
          more: [
            act(Act.repeat, l10n.repeatVideo, on: media.repeats),
            act(Act.sectionStart, l10n.sectionFrom, keys: from ? '' : step),
            act(Act.sectionEnd, l10n.sectionTo, keys: from && !to ? step : ''),
            if (from || to) act(Act.sectionOff, l10n.sectionOff, keys: from && to ? step : ''),
          ],
        ),
      ],
      [
        if (!playback.compares) act(Act.smooth, l10n.smooth, on: playback.smooth),
        _Line(
          l10n.sound,
          more: [
            if (sounds)
              for (final (i, track) in media.sound.indexed)
                set(Setting.soundTrack, track.id, trackText(l10n, track, i + 1), on: track.selected),
            act(Act.mute, l10n.mute, on: media.muted),
            adjust(Panel.sound),
          ],
        ),
        _Line(
          l10n.subtitles,
          more: [
            set(Setting.subtitles, 'no', l10n.off, on: !media.subtitles.any((track) => track.selected)),
            for (final (i, track) in media.subtitles.indexed)
              _Line(
                trackText(l10n, track, i + 1),
                on: track.selected,
                onTap: () => controls
                  ..set(Setting.subtitlesShown, true)
                  ..set(Setting.subtitles, track.id),
              ),
            _Line(l10n.addSubtitles, onTap: () => widget.pick(playback.addSubtitles, kind: FileKind.subtitles)),
            adjust(Panel.subtitles),
          ],
        ),
        _Line(
          l10n.aspect,
          more: [
            set(Setting.aspect, 'no', l10n.original, on: media.aspect == null),
            for (final name in Media.aspects.keys) set(Setting.aspect, name, name, on: media.aspect == name),
            act(Act.fill, l10n.fillWindow, on: media.fills),
            adjust(Panel.picture),
          ],
        ),
      ],
      [
        act(Act.fullScreen, playback.status.fullScreen ? l10n.leaveFullScreen : l10n.fullScreen),
        // The small one is there always
        if (!playback.small && can(Act.onTop)) act(Act.onTop, l10n.windowOnTop, on: playback.onTop),
      ],
      [if (can(Act.screenshot)) act(Act.screenshot, l10n.screenshot), act(Act.copyPicture, l10n.copyPicture)],
      [
        act(Act.open, l10n.openFile),
        if (playback.isFile && can(Act.showFile)) act(Act.showFile, l10n.showInFolder),
        act(Act.details, l10n.fileDetails),
        act(Act.showKeys, l10n.keys),
        act(Act.close, l10n.closeVideo),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) => _build(constraints.biggest));

  Widget _build(Size size) {
    const margin = 4.0;
    double within(double from, double length, double space) =>
        math.max(margin, math.min(from, space - length - margin));
    final x = within(widget.at.dx, _width, size.width);
    // At the left where the right has no room; a small window has none on either side, and the list lies over the menu
    final [right, left] = [x + _width - 3, x - _width + 3];
    final beside = [right, left].where((x) => x >= margin && x + _width + margin <= size.width).firstOrNull;

    final groups = _groups(L10n.of(context));
    var index = 0;
    final lines = <Widget>[];
    var top = _edge; // of the line whose list is open
    List<_Line>? more;
    for (final (i, group) in groups.indexed) {
      if (i > 0) lines.add(const Divider(height: _gap, thickness: 1, color: Look.edge));
      for (final line in group) {
        final at = index++;
        if (at == _open) {
          more = line.more;
          top = _edge + at * _line + i * _gap;
        }
        void open() {
          _rest?.cancel();
          final wanted = line.more.isEmpty ? null : at;
          if (wanted != _open) setState(() => _open = wanted);
        }

        lines.add(
          _row(
            line,
            open: at == _open,
            onEnter: beside == null
                ? null
                : () {
                    _rest?.cancel();
                    _rest = Timer(const Duration(milliseconds: 150), open);
                  },
            onTap: line.more.isEmpty ? () => _do(line) : open,
          ),
        );
      }
    }
    final height = math.min(2 * _edge + 2 + index * _line + (groups.length - 1) * _gap, size.height - 2 * margin);
    final y = within(widget.at.dy, height, size.height);
    final scrolled = _scroll.hasClients ? _scroll.offset : 0.0;
    final length = math.min(2 * _edge + 2 + (more?.length ?? 0) * _line, size.height - 2 * margin);
    return Stack(
      children: [
        Positioned(
          left: x,
          top: y,
          width: _width,
          height: height,
          child: _list(Layer.menu, const ValueKey('menu'), lines, controller: _scroll),
        ),
        if (more != null)
          Positioned(
            left: beside ?? x,
            top: within(y + top - _edge - scrolled, length, size.height),
            width: _width,
            height: length,
            child: _list(Layer.submenu, ValueKey(_open), [for (final line in more) _row(line, onTap: () => _do(line))]),
          ),
      ],
    );
  }

  /// Before the action, which may open something else.
  void _do(_Line line) {
    widget.controls.closeMenu();
    line.onTap!();
  }

  Widget _list(Layer layer, Key key, List<Widget> lines, {ScrollController? controller}) => OnPicture(
    layer: layer,
    child: Container(
      key: key,
      decoration: BoxDecoration(
        color: Look.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Look.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        controller: controller,
        primary: false,
        padding: const EdgeInsets.symmetric(vertical: _edge),
        children: lines,
      ),
    ),
  );

  Widget _row(_Line line, {bool open = false, VoidCallback? onEnter, required VoidCallback onTap}) => SizedBox(
    height: _line,
    child: MenuLine(
      name: line.name,
      keys: line.keys,
      on: line.on,
      opens: line.more.isNotEmpty,
      lit: open,
      onEnter: onEnter,
      onTap: onTap,
    ),
  );
}

/// What a line of the menu looks like: a mark for what is on, the name, and at the right its key or an arrow to its list.
class MenuLine extends StatefulWidget {
  final String name;
  final String keys;
  final bool on;
  final bool opens;
  final bool lit;
  final VoidCallback? onEnter;
  final VoidCallback onTap;
  const MenuLine({
    super.key,
    required this.name,
    required this.keys,
    required this.on,
    required this.opens,
    required this.lit,
    required this.onEnter,
    required this.onTap,
  });

  @override
  State<MenuLine> createState() => _MenuLineState();
}

class _MenuLineState extends State<MenuLine> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final MenuLine(:name, :keys, :on, :opens, :lit, :onEnter, :onTap) = widget;
    return Semantics(
      button: true,
      checked: on ? true : null,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          setState(() => _hovered = true);
          onEnter?.call();
        },
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 5),
            padding: const EdgeInsets.only(left: 6, right: 8),
            decoration: BoxDecoration(
              color: _hovered || lit ? const Color(0x2EFFFFFF) : null,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                SizedBox(width: 25, child: on ? const Icon(Icons.check, size: 16, color: Look.accent) : null),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Look.text, fontSize: 13),
                  ),
                ),
                if (keys.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(keyText(keys), style: const TextStyle(color: Look.soft, fontSize: 12)),
                  ),
                if (opens) const Icon(Icons.chevron_right, size: 17, color: Look.soft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
