import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../../model/media.dart';
import '../../model/player_status.dart';
import '../../model/shortfall.dart';
import '../../model/smoothing.dart';
import '../../ports/files.dart';
import '../../state/controls.dart';
import '../../state/demo_comparison.dart';
import '../../state/playback.dart';
import '../../state/touch.dart';
import '../device_texts.dart';
import '../labels.dart';
import '../room.dart';
import 'comparing.dart';
import 'fingers.dart';
import 'key_names.dart';
import 'menu.dart';
import 'on_picture.dart';
import 'panels.dart';
import 'parts.dart';
import 'performance.dart';
import 'seek_bar.dart';
import 'video_view.dart';

/// The picture with its controls: the file and the window above, playback below, one panel over the right side of the film. What a small window has no room for is
/// in one panel, [Panel.more].
class ControlsView extends StatefulWidget {
  final Playback playback;

  /// See [PlayPage.comparison].
  final DemoComparison? comparison;
  final Files files;
  const ControlsView({super.key, required this.playback, required this.comparison, required this.files});

  @override
  State<ControlsView> createState() => _ControlsViewState();
}

class _ControlsViewState extends State<ControlsView> {
  Controls get _controls => widget.playback.controls;
  late final _layers = PictureLayers(
    widget.playback.window.pictureBelow ? null : widget.playback.player,
    phone: widget.playback.handheld != null,
  );
  late final _touch = switch (widget.playback.handheld) {
    final phone? => Touch(_controls, phone),
    null => null,
  };
  final _focus = FocusNode();
  static const _fade = Duration(milliseconds: 140);
  double _barHeight(double width) =>
      (_touch == null ? 86 : 110 + MediaQuery.paddingOf(context).bottom) +
      (_BottomBar.timeApart(context, width, phone: _touch != null) ? MediaQuery.textScalerOf(context).scale(20) : 0);

  @override
  void initState() {
    super.initState();
    _controls
      ..outside = _outside
      ..wake();
  }

  @override
  void dispose() {
    _single?.cancel();
    _controls.leave();
    _touch?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pick(void Function(String file) use, {FileKind kind = FileKind.video}) async {
    if (await widget.files.pick(multiple: false, kind: kind) case [final file]) use(widget.files.take(file));
  }

  /// The place of a click, for as long as a second one makes it a double click, and whether the film was paused before.
  (Offset, bool?)? _clicked;
  Timer? _single;

  /// Pauses at once and not only when no second click has come: that would be a third of a second later. The second one takes it back.
  /// A finger, which has nothing to wake the bars with, does that first.
  void _click(Offset at, PointerDeviceKind kind) {
    final open = _controls.menu != null || _controls.panel != null;
    if (kind == PointerDeviceKind.touch && widget.playback.window.pictureBelow && !open) {
      return _controls.shown ? _controls.sleep() : _controls.wake();
    }
    if (_clicked case (final first, final paused) when (first - at).distance < kDoubleTapSlop) {
      _clicked = null;
      if (paused != null) widget.playback.player.command(['set_property', 'pause', paused]);
      _controls.act(Act.fullScreen);
      return;
    }
    _clicked = (at, open ? null : widget.playback.status.paused);
    _single?.cancel();
    _single = Timer(kDoubleTapTimeout, () => _clicked = null);
    if (_controls.menu != null) {
      _controls.closeMenu();
    } else {
      open ? _controls.toggle(null) : _controls.act(Act.playPause);
    }
  }

  Future<void> _outside(Act act) async {
    switch (act) {
      case Act.showFile when widget.playback.isFile:
        await widget.files.show(widget.playback.status.address!);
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
        listenable: Listenable.merge([_controls, _touch]),
        builder: (context, _) => LayoutBuilder(builder: (context, constraints) => _view(context, constraints.biggest)),
      ),
    ),
  );

  Widget _view(BuildContext context, Size size) {
    final shown = _controls.shown;
    final folded = _foldedAt(size.width, lettersOf(context));
    _controls.covered = math.min(0.4, _barHeight(size.width) / math.max(1, size.height));
    final small = size.height < 420;
    // The panel lies over the film, which stays as it is. That for subtitles is above them
    final low = small
        ? 8.0
        : _controls.panel == Panel.subtitles
        ? size.height * 0.3
        : _barHeight(size.width) + 4;
    return MouseRegion(
      cursor: shown ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onHover: (event) => event.delta == Offset.zero ? null : _controls.wake(),
      onExit: (_) => _controls.sleep(),
      child: GestureDetector(
        // Also on the bars, as in other players
        onSecondaryTapUp: (event) => _controls.openMenu(event.localPosition),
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
              child: switch (_touch) {
                final touch? => Fingers(
                  touch: touch,
                  child: VideoView(window: widget.playback.window),
                ),
                null => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (event) => _click(event.localPosition, event.kind),
                  onPanStart: (_) => widget.playback.status.fullScreen ? null : widget.playback.window.drag(),
                  child: VideoView(window: widget.playback.window),
                ),
              },
            ),
            if (widget.comparison?.shown case final halves?)
              Positioned(
                top: MediaQuery.paddingOf(context).top + HalfNames.topIn(size, widget.playback.status),
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: OnPicture(
                    layer: Layer.names,
                    child: HalfNames(halves: halves),
                  ),
                ),
              ),
            if (_controls.performance && !widget.playback.compares)
              Positioned(
                top: (_touch == null ? 0 : MediaQuery.paddingOf(context).top) + 60,
                left: (_touch == null ? 0 : MediaQuery.paddingOf(context).left) + 12,
                child: IgnorePointer(
                  child: OnPicture(
                    layer: Layer.performance,
                    // Smaller on a phone that lies, and with large letters
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                          0,
                          size.width - 24 - (_touch == null ? 0 : MediaQuery.paddingOf(context).horizontal),
                        ),
                        maxHeight: math.max(
                          0,
                          size.height - 68 - (_touch == null ? 0 : MediaQuery.paddingOf(context).vertical),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topLeft,
                        child: Performance(playback: widget.playback),
                      ),
                    ),
                  ),
                ),
              ),
            _bar(
              shown: shown,
              layer: Layer.topBar,
              alignment: Alignment.topCenter,
              child: _TopBar(controls: _controls),
            ),
            _bar(
              shown: shown,
              layer: Layer.bottomBar,
              alignment: Alignment.bottomCenter,
              child: _BottomBar(controls: _controls, comparison: widget.comparison, folded: folded, width: size.width),
            ),
            // Below the bar with its buttons, far from subtitles
            if (widget.playback.shortfall case final why?)
              Positioned(
                top: (_touch == null ? 0 : MediaQuery.paddingOf(context).top) + 60,
                right: (_touch == null ? 0 : MediaQuery.paddingOf(context).right) + 12,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.min(380, size.width - 24)),
                  child: OnPicture(
                    layer: Layer.notice,
                    child: _ShortfallNotice(why: why, playback: widget.playback),
                  ),
                ),
              ),
            if (_controls.panel case final panel? when _touch != null) _sheet(panel, size, folded),
            if (_controls.panel case final panel? when _touch == null)
              Positioned(
                right: 12,
                bottom: low,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(120, size.height - low - (small ? 8 : 60)),
                    maxWidth: size.width - 24,
                  ),
                  child: OnPicture(
                    key: ValueKey(panel),
                    layer: Layer.panel,
                    child: PanelCard(controls: _controls, comparison: widget.comparison, pick: _pick, folded: folded),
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
            if (_controls.menu case final at?) PictureMenu(key: ValueKey(at), controls: _controls, at: at, pick: _pick),
          ],
        ),
      ),
    );
  }

  /// The panel of a phone: from below where it is held upright, else at the right side.
  Widget _sheet(Panel panel, Size size, List<Panel> folded) {
    final upright = size.width < 600, edges = MediaQuery.paddingOf(context);
    final width = upright ? size.width : math.min(360 + edges.right, size.width);
    return Align(
      alignment: upright ? Alignment.bottomCenter : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: upright ? size.height * 0.62 : size.height),
        child: PanelCard(
          key: ValueKey(panel),
          controls: _controls,
          comparison: widget.comparison,
          pick: _pick,
          folded: folded,
          width: null,
          edges: EdgeInsets.only(right: edges.right, bottom: edges.bottom),
        ),
      ),
    );
  }

  Widget _bar({required bool shown, required Layer layer, required Alignment alignment, required Widget child}) =>
      Align(
        alignment: alignment,
        child: _Fading(
          shown: shown,
          duration: _fade,
          builder: (animation) => Listener(
            onPointerDown: (_) => _controls.wake(),
            child: MouseRegion(
              onEnter: (_) => _controls.held = true,
              onExit: (_) => _controls.held = false,
              child: OnPicture(
                layer: layer,
                child: FadeTransition(opacity: animation, child: child),
              ),
            ),
          ),
        ),
      );

  /// The panels whose buttons a window of this width has no room for.
  static List<Panel> _foldedAt(double width, double letters) => [
    if (width < 560) Panel.sound,
    if (width < 640 * letters) Panel.speed, // its button can have a text
    if (width < 860) ...[Panel.picture, Panel.chapters],
  ];

  Widget? _ofFingers(L10n l10n, Touch touch) {
    final (:what, :value) = touch.swiped ?? (what: null, value: 0.0);
    return switch (what) {
      Swipe.brightness => _Notice(icon: Icons.brightness_6, text: '${(100 * value).round()}%', share: value),
      Swipe.volume => _Notice(
        icon: value > 0 ? Icons.volume_up : Icons.volume_off,
        text: '${(100 * value).round()}%',
        share: value,
      ),
      null when touch.fast => _Notice(icon: Icons.fast_forward, text: l10n.times(shortNumber(Touch.fastSpeed))),
      null when touch.skipped != 0 => _Notice(
        icon: touch.skipped < 0 ? Icons.fast_rewind : Icons.fast_forward,
        text: l10n.secondsText('${touch.skipped > 0 ? '+' : '−'}${touch.skipped.abs()}'),
      ),
      null => switch (_controls.dragged) {
        final to? => _Notice(text: '${timeText(to)} / ${timeText(widget.playback.status.duration)}'),
        null => null,
      },
    };
  }

  /// What waits, or what a key has just done.
  Widget? _middle(BuildContext context) {
    final l10n = L10n.of(context);
    final Playback(:motion, :smooth) = widget.playback;
    final media = _controls.media;
    if (motion == Motion.opening || media.waits) return _Notice(icon: Icons.hourglass_empty, text: l10n.opening);
    if (_touch case final touch?) {
      if (_ofFingers(l10n, touch) case final done?) return done;
    }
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
        text: '${l10n.height}  ${heightText(l10n, 100 - _controls.subtitlePlace)}',
      ),
      Shows.aspect => _Notice(icon: Icons.aspect_ratio, text: media.aspect ?? l10n.original),
      Shows.fill => _Notice(icon: Icons.aspect_ratio, text: '${l10n.fillWindow}  ${onOff(media.fills)}'),
      Shows.smooth => _Notice(icon: Icons.auto_awesome_motion, text: smooth ? l10n.smoothOn : l10n.smoothOff),
      Shows.onTop => _Notice(
        icon: Icons.push_pin_outlined,
        text: '${l10n.windowOnTop}  ${onOff(widget.playback.onTop)}',
      ),
      Shows.copied => _Notice(icon: Icons.copy, text: _controls.copied ? l10n.pictureCopied : l10n.notCopied),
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
  const _TopBar({required this.controls});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final Playback(:status, :small) = controls.playback;
    final entries = status.media.entries;
    final at = entries.indexWhere((entry) => entry.current) + 1;
    final edges = MediaQuery.paddingOf(context); // of a phone
    final bar = Padding(
      padding: edges.copyWith(bottom: 0) + const EdgeInsets.fromLTRB(12, 10, 12, 20),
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
                text: controls.playback.compares ? l10n.halves : status.title,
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
              if (controls.can(Act.smallWindow))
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
  final DemoComparison? comparison;
  const _BottomBar({required this.controls, required this.comparison, required this.folded, required this.width});

  @override
  Widget build(BuildContext context) => _Shade(
    up: false,
    child: Padding(
      padding:
          MediaQuery.paddingOf(context).copyWith(top: 0) +
          EdgeInsets.fromLTRB(12, PictureScope.onPhone(context) ? 0 : 10, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SeekBar(controls: controls),
          ),
          if (timeApart(context, width, phone: PictureScope.onPhone(context)))
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Align(alignment: Alignment.centerLeft, child: _time()),
            ),
          _buttons(context),
        ],
      ),
    ),
  );

  /// Whether the buttons leave no room for the time, which then stands above them.
  static bool timeApart(BuildContext context, double width, {required bool phone}) {
    final letters = lettersOf(context);
    return phone ? width < 440 * letters : letters > 1 && width < 400 * letters;
  }

  Widget _time() => ListenableBuilder(
    listenable: controls.playback.player.position,
    builder: (context, _) => Text(
      [
        timeText(controls.dragged ?? controls.playback.player.position.value),
        if (controls.playback.status.duration > Duration.zero) timeText(controls.playback.status.duration),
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
  );

  Widget _buttons(BuildContext context) {
    final letters = lettersOf(context);
    final l10n = L10n.of(context);
    final status = controls.playback.status;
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
        // A phone has its own keys for the volume
        if (width >= 400 && !PictureScope.onPhone(context))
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
          child: timeApart(context, width, phone: PictureScope.onPhone(context)) ? const SizedBox.shrink() : _time(),
        ),
        ButtonGroup(
          children: [
            if (!controls.playback.compares) ...[
              PictureButton(
                icon: Icons.auto_awesome_motion,
                label: width >= 560 * letters
                    ? _rate(l10n, wide: width >= 760 * letters)
                    : PictureScope.onPhone(context) || width < 300 * letters
                    ? null
                    : _quality(l10n), // a browser on a phone: the icon alone does not say that there is a choice
                name: '${l10n.smooth}  ·  ${motionText(l10n, controls.playback)}',
                color: controls.playback.motion == Motion.failed ? const Color(0xFFFFB4AB) : null,
                selected: controls.panel == Panel.smooth || status.smoothing != null,
                onTap: () => controls.toggle(Panel.smooth),
              ),
              if (width >= 1000) act(Act.performance, Icons.insights, l10n.performance, selected: controls.performance),
            ],
            if (comparison case final comparison? when comparison.offered)
              open(
                Panel.comparison,
                Icons.vertical_split,
                label: width >= 560 * letters && comparison.shown != null
                    ? rightName(l10n, comparison.shown!.right)
                    : null,
                selected: comparison.shown != null,
              ),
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
            if (folded.isNotEmpty) open(Panel.more, Icons.more_horiz),
          ],
        ),
        if (controls.can(Act.fullScreen))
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

  String _quality(L10n l10n) => switch (controls.playback) {
    Playback(smooth: false) => l10n.off,
    Playback(:final preset?) => presetLabel(l10n, preset),
    Playback(:final byHand) => byHand!,
  };

  String _rate(L10n l10n, {required bool wide}) {
    final Playback(:motion, :status) = controls.playback;
    String whole(double fps) => shortNumber(fps, digits: (fps - fps.round()).abs() < 0.05 ? 0 : 1);
    return switch (motion) {
      Motion.smooth ||
      Motion.slow => '${whole(status.sourceFps)} → ${motion == Motion.slow ? status.seen.round() : whole(status.fps)}',
      Motion.preparing => wide ? l10n.preparing : '…',
      _ => status.sourceFps > 0 ? whole(status.sourceFps) : '',
    };
  }
}

/// That new frames are missing, why, and the one thing that helps.
class _ShortfallNotice extends StatelessWidget {
  final Shortfall why;
  final Playback playback;
  const _ShortfallNotice({required this.why, required this.playback});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        decoration: BoxDecoration(
          color: Look.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Look.edge),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 8,
          children: [
            Text(
              DeviceTexts(l10n, processor: playback.speedTest.processor).shortfall(why),
              style: const TextStyle(color: Look.text, fontSize: 13.5, height: 1.4),
            ),
            if (playback.smoothHelps)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Look.accent, minimumSize: const Size(0, 36)),
                onPressed: () => playback.preset = Preset.smooth,
                child: Text(l10n.useSmooth),
              ),
          ],
        ),
      ),
    );
  }
}
