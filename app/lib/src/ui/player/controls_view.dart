import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../../model/media.dart';
import '../../model/player_status.dart';
import '../../model/smoothing.dart';
import '../../ports/files.dart';
import '../../state/controls.dart';
import '../../state/playback.dart';
import '../labels.dart';
import 'key_names.dart';
import 'on_picture.dart';
import 'panels.dart';
import 'parts.dart';
import 'performance.dart';
import 'seek_bar.dart';
import 'video_view.dart';

/// The picture with its controls: the file and the window above, playback below, one panel at the right. What a small window has no room for is
/// in one panel, [Panel.more].
class ControlsView extends StatefulWidget {
  final Playback playback;
  final Files files;
  const ControlsView({super.key, required this.playback, required this.files});

  @override
  State<ControlsView> createState() => _ControlsViewState();
}

class _ControlsViewState extends State<ControlsView> {
  Controls get _controls => widget.playback.controls;
  late final _layers = PictureLayers(widget.playback.player);
  final _focus = FocusNode();
  static const _fade = Duration(milliseconds: 140);
  static const _barHeight = 86.0;

  @override
  void initState() {
    super.initState();
    _controls
      ..outside = _outside
      ..wake();
  }

  @override
  void dispose() {
    _controls.leave();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pick(void Function(String file) use, {FileKind kind = FileKind.video}) async {
    if (await widget.files.pick(multiple: false, kind: kind) case [final file]) use(file.path);
  }

  Future<void> _outside(Act act) async {
    switch (act) {
      case Act.open:
        await _pick(widget.playback.open);
      case Act.paste:
        final copied = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim().replaceAll('"', '') ?? '';
        if (copied.contains('://') || p.isAbsolute(copied)) await widget.playback.open(copied);
      case _:
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final name = keyName(event);
    if (name == null) return KeyEventResult.ignored;
    if (!node.hasPrimaryFocus) {
      // A link is being typed
      if (name != 'ESC') return KeyEventResult.ignored;
      node.requestFocus();
    }
    _controls.key(name, again: event is KeyRepeatEvent);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PictureScope(
    layers: _layers,
    child: Focus(
      autofocus: true,
      focusNode: _focus,
      onKeyEvent: _key,
      child: ListenableBuilder(
        listenable: _controls,
        builder: (context, _) => LayoutBuilder(builder: (context, constraints) => _view(context, constraints.biggest)),
      ),
    ),
  );

  Widget _view(BuildContext context, Size size) {
    final shown = _controls.shown;
    final folded = _foldedAt(size.width);
    _controls.covered = math.min(0.4, _barHeight / math.max(1, size.height));
    // A wide window shows the whole film beside the panel, so that a change is seen
    _controls.aside = _controls.panel != null && size.width >= 900 ? (PanelCard.width + 24) / size.width : 0;
    final alone = widget.playback.alone;
    return MouseRegion(
      cursor: shown ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onHover: (event) => event.delta == Offset.zero ? null : _controls.wake(),
      onExit: (_) => _controls.sleep(),
      child: Stack(
        key: _layers.picture,
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerDown: (event) {
              _focus.requestFocus();
              final act = switch (event.buttons) {
                kBackMouseButton => Act.previousFile,
                kForwardMouseButton => Act.nextFile,
                _ => null,
              };
              if (act != null) _controls.act(act);
            },
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => _controls.wheel(event.scrollDelta.dy < 0),
              );
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _controls.panel == null ? _controls.act(Act.playPause) : _controls.toggle(null),
              onDoubleTap: () => _controls.act(Act.fullScreen),
              onPanStart: (_) => widget.playback.status.fullScreen ? null : widget.playback.window.drag(),
              child: VideoView(window: widget.playback.window),
            ),
          ),
          if (_controls.performance)
            Positioned(
              top: 60,
              left: 12,
              child: IgnorePointer(
                child: OnPicture(
                  layer: Layer.performance,
                  child: Performance(playback: widget.playback),
                ),
              ),
            ),
          _bar(
            shown: shown,
            layer: Layer.topBar,
            alignment: Alignment.topCenter,
            child: _TopBar(controls: _controls, alone: alone),
          ),
          _bar(
            shown: shown,
            layer: Layer.bottomBar,
            alignment: Alignment.bottomCenter,
            child: _BottomBar(controls: _controls, folded: folded, width: size.width),
          ),
          if (_controls.panel case final panel?)
            Positioned(
              right: 12,
              bottom: size.height < 420 ? 8 : _barHeight + 4,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(120, size.height - (size.height < 420 ? 16 : _barHeight + 4 + 60)),
                  maxWidth: size.width - 24,
                ),
                child: OnPicture(
                  key: ValueKey(panel),
                  layer: Layer.panel,
                  child: PanelCard(controls: _controls, pick: _pick, folded: folded),
                ),
              ),
            ),
          if (_middle(context) case final middle?)
            Align(
              alignment: const Alignment(0, -0.55),
              child: IgnorePointer(
                child: OnPicture(layer: Layer.middle, child: middle),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bar({required bool shown, required Layer layer, required Alignment alignment, required Widget child}) =>
      Align(
        alignment: alignment,
        child: _Fading(
          shown: shown,
          duration: _fade,
          builder: (animation) => MouseRegion(
            onEnter: (_) => _controls.held = true,
            onExit: (_) => _controls.held = false,
            child: OnPicture(
              layer: layer,
              child: FadeTransition(opacity: animation, child: child),
            ),
          ),
        ),
      );

  /// The panels whose buttons a window of this width has no room for.
  static List<Panel> _foldedAt(double width) => [
    if (width < 560) ...[Panel.smooth, Panel.sound],
    if (width < 640) Panel.speed,
    if (width < 860) ...[Panel.picture, Panel.chapters],
  ];

  /// What waits, or what a key has just done.
  Widget? _middle(BuildContext context) {
    final l10n = L10n.of(context);
    final Playback(:motion, :smooth, :right) = widget.playback;
    final media = _controls.media;
    if (motion == Motion.opening || media.waits) return _Notice(icon: Icons.hourglass_empty, text: l10n.opening);
    String selected(List<Track> tracks) {
      final at = tracks.indexWhere((track) => track.selected);
      if (at < 0) return l10n.off;
      return [?tracks[at].title, ?languageName(tracks[at].language)].firstOrNull ?? l10n.track(at + 1);
    }

    String signed(double seconds) => l10n.secondsText('${seconds > 0.005 ? '+' : ''}${shortNumber(seconds)}');
    String onOff(bool on) => on ? l10n.on : l10n.off;
    return switch (_controls.shows) {
      null || Shows.controls => null,
      Shows.volume => _Notice(
        icon: media.muted ? Icons.volume_off : Icons.volume_up,
        text: media.muted ? l10n.muted : '${media.volume.round()}%',
        share: media.muted ? 0 : media.volume / media.loudest,
      ),
      Shows.speed => _Notice(icon: Icons.speed, text: l10n.times(shortNumber(media.speed))),
      Shows.repeat => _Notice(icon: Icons.repeat, text: '${l10n.repeatVideo}  ${onOff(media.repeats)}'),
      Shows.section => _Notice(
        icon: Icons.repeat,
        text: media.sectionStart == null
            ? l10n.sectionOff
            : '${timeText(media.sectionStart!)} – ${media.sectionEnd == null ? '' : timeText(media.sectionEnd!)}',
      ),
      Shows.soundTrack => _Notice(icon: Icons.music_note, text: selected(media.sound)),
      Shows.soundDelay => _Notice(icon: Icons.music_note, text: signed(media.soundDelay)),
      Shows.subtitles => _Notice(
        icon: Icons.subtitles_outlined,
        text: media.subtitlesShown ? selected(media.subtitles) : l10n.off,
      ),
      Shows.subtitleDelay => _Notice(icon: Icons.subtitles_outlined, text: signed(media.subtitleDelay)),
      Shows.subtitleSize => _Notice(icon: Icons.format_size, text: '${(100 * media.subtitleSize).round()}%'),
      Shows.subtitlePlace => _Notice(
        icon: Icons.subtitles_outlined,
        text: '${l10n.height}  ${(100 - _controls.subtitlePlace).round()}%',
      ),
      Shows.aspect => _Notice(icon: Icons.aspect_ratio, text: media.aspect ?? l10n.original),
      Shows.fill => _Notice(icon: Icons.aspect_ratio, text: '${l10n.fillWindow}  ${onOff(media.fills)}'),
      Shows.smooth => _Notice(icon: Icons.auto_awesome_motion, text: smooth ? l10n.smoothOn : l10n.smoothOff),
      Shows.compare => _Notice(
        icon: Icons.vertical_split,
        text: switch (right) {
          null => l10n.halvesOff,
          RightHalf.film => l10n.halvesOn,
          final half => half.name.toUpperCase(),
        },
      ),
      Shows.saved => _Notice(
        icon: Icons.photo_camera_outlined,
        text: switch (_controls.saved) {
          final file? => l10n.savedAs(p.windows.basename(file)),
          _ => l10n.notSaved,
        },
      ),
    };
  }
}

/// [builder] is there as long as anything of it can be seen.
class _Fading extends StatefulWidget {
  final bool shown;
  final Duration duration;
  final Widget Function(Animation<double> animation) builder;
  const _Fading({required this.shown, required this.duration, required this.builder});

  @override
  State<_Fading> createState() => _FadingState();
}

class _FadingState extends State<_Fading> with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(vsync: this, duration: widget.duration, value: widget.shown ? 1 : 0)
    ..addStatusListener((status) => setState(() {}));

  @override
  void didUpdateWidget(_Fading old) {
    super.didUpdateWidget(old);
    if (widget.shown != old.shown) widget.shown ? _animation.forward() : _animation.reverse();
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _animation.isDismissed && !widget.shown ? const SizedBox.shrink() : widget.builder(_animation);
}

class _Notice extends StatelessWidget {
  final IconData? icon;
  final String text;
  final double? share;
  const _Notice({this.icon, required this.text, this.share});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    constraints: const BoxConstraints(maxWidth: 480),
    decoration: BoxDecoration(
      color: Look.card,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Look.edge),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        if (icon != null) Icon(icon, size: 20, color: Look.text),
        if (share case final share?)
          SizedBox(
            width: 120,
            child: LinearProgressIndicator(
              value: share.clamp(0, 1),
              color: Look.accent,
              backgroundColor: const Color(0x40FFFFFF),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Look.text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              fontFeatures: Look.figures,
            ),
          ),
        ),
      ],
    ),
  );
}

class _TopBar extends StatelessWidget {
  final Controls controls;
  final bool alone;
  const _TopBar({required this.controls, required this.alone});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final Playback(:status, :small) = controls.playback;
    final entries = status.media.entries;
    final at = entries.indexWhere((entry) => entry.current) + 1;
    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
      child: Row(
        spacing: 8,
        children: [
          ButtonGroup(
            children: [
              PictureButton(
                icon: Icons.arrow_back,
                name: l10n.closeVideo,
                keys: Act.close.keys.first,
                onTap: () => controls.act(Act.close),
              ),
            ],
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: status.title,
                children: [
                  if (entries.length > 1)
                    TextSpan(
                      text: '    $at / ${entries.length}',
                      style: const TextStyle(color: Look.soft, fontWeight: FontWeight.normal),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Look.text,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(blurRadius: 6)],
                fontFeatures: Look.figures,
              ),
            ),
          ),
          ButtonGroup(
            children: [
              PictureButton(
                icon: Icons.video_library_outlined,
                name: l10n.videos,
                selected: controls.panel == Panel.files,
                onTap: () => controls.toggle(Panel.files),
              ),
              PictureButton(
                icon: Icons.keyboard_outlined,
                name: l10n.keys,
                keys: Act.showKeys.keys.first,
                selected: controls.panel == Panel.keys,
                onTap: () => controls.toggle(Panel.keys),
              ),
              PictureButton(
                icon: small ? Icons.open_in_full : Icons.picture_in_picture_alt,
                name: small ? l10n.normalWindow : l10n.smallWindow,
                keys: Act.smallWindow.keys.first,
                onTap: () => controls.act(Act.smallWindow),
              ),
            ],
          ),
        ],
      ),
    );
    return _Shade(up: true, child: bar);
  }
}

/// Darkens the picture under a bar, so that white can be read on snow.
class _Shade extends StatelessWidget {
  final bool up;
  final Widget child;
  const _Shade({required this.up, required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: up ? Alignment.topCenter : Alignment.bottomCenter,
        end: up ? Alignment.bottomCenter : Alignment.topCenter,
        colors: const [Color(0xB3000000), Color(0x00000000)],
      ),
    ),
    child: child,
  );
}

class _BottomBar extends StatelessWidget {
  final Controls controls;
  final List<Panel> folded;
  final double width;
  const _BottomBar({required this.controls, required this.folded, required this.width});

  @override
  Widget build(BuildContext context) => _Shade(
    up: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SeekBar(controls: controls),
          ),
          _buttons(context),
        ],
      ),
    ),
  );

  Widget _buttons(BuildContext context) {
    final l10n = L10n.of(context);
    final Playback(:status, :right) = controls.playback;
    final media = status.media;
    PictureButton act(Act act, IconData icon, String name, {bool selected = false}) =>
        PictureButton(icon: icon, name: name, keys: act.keys.first, selected: selected, onTap: () => controls.act(act));
    PictureButton open(Panel panel, IconData icon, {String? label, bool selected = false}) => PictureButton(
      icon: icon,
      label: label,
      name: panelLabel(l10n, panel),
      selected: selected || controls.panel == panel,
      onTap: () => controls.toggle(panel),
    );
    bool has(Panel panel) => !folded.contains(panel);
    return Row(
      spacing: 8,
      children: [
        ButtonGroup(
          children: [
            if (width >= 560 && media.entries.length > 1)
              act(Act.previousFile, Icons.skip_previous, l10n.previousVideo),
            act(
              Act.playPause,
              status.playing ? Icons.pause : Icons.play_arrow,
              status.playing ? l10n.pause : l10n.play,
            ),
            if (width >= 560 && media.entries.length > 1) act(Act.nextFile, Icons.skip_next, l10n.nextVideo),
          ],
        ),
        if (width >= 400)
          ButtonGroup(
            children: [
              act(
                Act.mute,
                media.muted || media.volume == 0
                    ? Icons.volume_off
                    : media.volume < 50
                    ? Icons.volume_down
                    : Icons.volume_up,
                media.muted ? l10n.soundOn : l10n.mute,
              ),
              if (width >= 720)
                SizedBox(
                  width: 92,
                  child: ThinSlider(
                    value: media.muted ? 0 : media.volume,
                    max: media.loudest,
                    label: l10n.volume,
                    onChanged: (volume) => controls
                      ..set(Setting.muted, false)
                      ..set(Setting.volume, volume.roundToDouble()),
                  ),
                ),
              if (width >= 720) const SizedBox(width: 8),
            ],
          ),
        Expanded(
          child: ListenableBuilder(
            listenable: controls.playback.player.position,
            builder: (context, _) => Text(
              [
                timeText(controls.dragged ?? controls.playback.player.position.value),
                if (status.duration > Duration.zero) timeText(status.duration),
              ].join(' / '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Look.text,
                fontSize: 13,
                shadows: [Shadow(blurRadius: 6)],
                fontFeatures: Look.figures,
              ),
            ),
          ),
        ),
        if (has(Panel.smooth))
          ButtonGroup(
            children: [
              PictureButton(
                icon: Icons.auto_awesome_motion,
                label: _rate(l10n),
                name: '${l10n.smooth}  ·  ${motionText(l10n, controls.playback)}',
                color: controls.playback.motion == Motion.failed ? const Color(0xFFFFB4AB) : null,
                selected: controls.panel == Panel.smooth || status.smoothing != null,
                onTap: () => controls.toggle(Panel.smooth),
              ),
              if (width >= 1000) ...[
                act(Act.compare, Icons.vertical_split, l10n.halves, selected: right != null),
                act(Act.performance, Icons.insights, l10n.performance, selected: controls.performance),
              ],
            ],
          ),
        ButtonGroup(
          children: [
            if (has(Panel.chapters) && media.chapters.isNotEmpty) open(Panel.chapters, Icons.toc),
            open(Panel.subtitles, Icons.subtitles_outlined, selected: media.subtitles.any((track) => track.selected)),
            if (has(Panel.sound)) open(Panel.sound, Icons.music_note_outlined),
            if (has(Panel.speed))
              open(
                Panel.speed,
                Icons.speed,
                label: media.speed == 1 ? null : l10n.times(shortNumber(media.speed)),
                selected: media.speed != 1,
              ),
            if (has(Panel.picture)) open(Panel.picture, Icons.aspect_ratio),
            if (width >= 1000) act(Act.screenshot, Icons.photo_camera_outlined, l10n.screenshot),
            if (folded.isNotEmpty) open(Panel.more, Icons.more_horiz),
          ],
        ),
        ButtonGroup(
          children: [
            act(
              Act.fullScreen,
              status.fullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
              status.fullScreen ? l10n.leaveFullScreen : l10n.fullScreen,
            ),
          ],
        ),
      ],
    );
  }

  String _rate(L10n l10n) {
    final Playback(:motion, :status) = controls.playback;
    String whole(double fps) => shortNumber(fps, digits: (fps - fps.round()).abs() < 0.05 ? 0 : 1);
    return switch (motion) {
      Motion.smooth ||
      Motion.slow => '${whole(status.sourceFps)} → ${motion == Motion.slow ? status.seen.round() : whole(status.fps)}',
      Motion.preparing => '…',
      _ => status.sourceFps > 0 ? whole(status.sourceFps) : '',
    };
  }
}
