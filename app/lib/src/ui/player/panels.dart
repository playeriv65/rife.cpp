import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../../model/comparison.dart';
import '../../model/file_facts.dart';
import '../../model/media.dart';
import '../../model/player_status.dart';
import '../../model/smoothing.dart';
import '../../ports/files.dart';
import '../../state/controls.dart';
import '../../state/demo_comparison.dart';
import '../../state/playback.dart';
import '../../state/recent.dart';
import '../device_texts.dart';
import '../labels.dart';
import '../report.dart';
import 'key_names.dart';
import 'parts.dart';
import 'seek_bar.dart';

/// Chooses a file and does something with it.
typedef Pick = Future<void> Function(void Function(String file) use, {FileKind kind});

String panelLabel(L10n l10n, Panel panel) => switch (panel) {
  Panel.smooth => l10n.smooth,
  Panel.comparison => l10n.halves,
  Panel.sound => l10n.sound,
  Panel.subtitles => l10n.subtitles,
  Panel.speed => l10n.playback,
  Panel.chapters => l10n.chapters,
  Panel.picture => l10n.picture,
  Panel.files => l10n.videos,
  Panel.keys => l10n.keys,
  Panel.details => l10n.fileDetails,
  Panel.more => l10n.moreControls,
};

String trackText(L10n l10n, Track track, int number) {
  final names = [?track.title, ?languageName(track.language)];
  return names.isEmpty ? l10n.track(number) : names.join('  ·  ');
}

/// The speeds that are chosen with one click.
const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// The open panel: everything about one subject at once, beside the film that goes on.
class PanelCard extends StatelessWidget {
  final Controls controls;

  /// See [PlayPage.comparison].
  final DemoComparison? comparison;
  final Pick pick;

  /// What [Panel.more] holds: the panels whose buttons have no room.
  final List<Panel> folded;

  /// null: as wide as there is room, a sheet at the edge of a phone.
  final double? width;

  /// What the system covers of it.
  final EdgeInsets edges;
  const PanelCard({
    super.key,
    required this.controls,
    required this.comparison,
    required this.pick,
    required this.folded,
    this.width = 320,
    this.edges = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final panel = controls.panel!;
    return Container(
      width: width,
      decoration: BoxDecoration(
        // A sheet lies over the bar with its buttons, which would shine through
        color: width == null ? Look.card.withValues(alpha: 1) : Look.card,
        borderRadius: BorderRadius.circular(Look.radius),
        border: Border.all(color: Look.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Look.text, fontSize: 13.5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(18, 8, 8 + edges.right, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        panelLabel(l10n, panel),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    PictureButton(
                      icon: Icons.close,
                      name: l10n.close,
                      keys: Act.leave.keys.first,
                      onTap: () => controls.toggle(null),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  key: ValueKey(panel),
                  shrinkWrap: true,
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18) + edges,
                  children: panel == Panel.more
                      ? [
                          for (final (i, one) in folded.indexed) ...[
                            if (i > 0) const Divider(height: 29, color: Look.edge),
                            Text(
                              panelLabel(l10n, one),
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            ..._content(context, l10n, one),
                          ],
                        ]
                      : _content(context, l10n, panel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Playback get _playback => controls.playback;
  Media get _media => controls.media;
  bool _has(Setting setting) => _playback.player.settings.contains(setting);

  List<Widget> _content(BuildContext context, L10n l10n, Panel panel) => switch (panel) {
    Panel.smooth => _smooth(l10n),
    Panel.comparison => _halves(l10n, comparison!),
    Panel.sound => _sound(l10n),
    Panel.subtitles => _subtitles(l10n),
    Panel.speed => _speed(l10n),
    Panel.chapters => _chapters(l10n),
    Panel.picture => _picture(l10n),
    Panel.files => _files(l10n),
    Panel.keys => _keys(l10n),
    Panel.details => [_Details(playback: _playback)],
    Panel.more => const [],
  };

  /// Another choice is computed first, if it is not there yet.
  List<Widget> _halves(L10n l10n, DemoComparison comparison) {
    final shown = comparison.shown;
    return [
      Heading(l10n.rightHalf),
      Pills(
        choices: {null: l10n.off, for (final right in RightHalf.values) right: rightName(l10n, right)},
        selected: shown?.right,
        onChosen: (right) => right == null ? comparison.off() : comparison.show(right: right),
      ),
      if (shown != null) ...[
        Heading(l10n.quality),
        for (final MapEntry(key: level, value: preset) in comparison.levels.entries)
          Choice(
            label: preset == null ? l10n.byHand : presetLabel(l10n, preset),
            below: levelLabel(l10n, level),
            selected: shown.level == level,
            onTap: () => comparison.show(level: level),
          ),
      ],
    ];
  }

  /// The presets before this one that are the same level on this computer.
  String? _sameAs(L10n l10n, Preset preset) {
    final level = _playback.levelOf(preset);
    final same = [
      for (final other in Preset.values.take(preset.index))
        if (level != null && _playback.levelOf(other) == level) presetLabel(l10n, other),
    ];
    return same.isEmpty ? null : l10n.sameLevel(same.last);
  }

  List<Widget> _smooth(L10n l10n) {
    final Playback(:status, :speeds, :speedTest, :preset, :byHand) = _playback;
    final busy = status.busy;
    final texts = DeviceTexts(l10n, processor: speedTest.processor);
    return [
      Toggle(l10n.smooth, on: _playback.smooth, onChanged: (_) => controls.act(Act.smooth)),
      Text(
        motionText(l10n, _playback),
        style: TextStyle(color: _playback.motion == Motion.failed ? const Color(0xFFFFB4AB) : Look.soft),
      ),
      if (_playback.motion == Motion.failed)
        if (_playback.notSmooth?.message case final why? when why.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(why, maxLines: 6, style: const TextStyle(fontSize: 12, color: Look.soft)),
          ),
      if (_playback.motion == Motion.failed)
        ReportButton(
          _playback.failedCode,
          builder: (open, label) => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: PanelButton(
              icon: Icons.outgoing_mail,
              label: label,
              onTap: () {
                // The film would go on behind the sheet
                _playback.pause();
                if (status.fullScreen) controls.act(Act.fullScreen);
                open();
              },
            ),
          ),
        ),
      if (status.suits(120)) ...[
        Heading(l10n.frameRate),
        Pills(choices: const {60: '60', 120: '120'}, selected: _playback.fps, onChosen: (fps) => _playback.fps = fps),
      ],
      Heading(l10n.quality),
      for (final each in Preset.values)
        Choice(
          label: presetLabel(l10n, each),
          tag: _sameAs(l10n, each),
          below: _aboutLevel(l10n, _playback, _playback.levelOf(each)),
          selected: preset == each,
          onTap: () => _playback.preset = each,
        ),
      if (_playback.levels != null) _ByHand(_playback),
      for (final note in [
        if (_playback.lowered case final level?) l10n.loweredTo(levelLabel(l10n, level)),
        if (byHand != null && (_playback.keepsUp(byHand) == false || _playback.motion == Motion.slow))
          texts.handTooSlow,
        if (byHand == null && speeds?.keepsUp(fps: _playback.fps) == false) texts.allTooSlow,
        if (busy > 0.5) texts.heavy((100 * busy).round().clamp(0, 100)),
        if (speedTest.gpu case final gpu? when speeds != null)
          speedTest.busy ? l10n.measuredBusy(gpu) : l10n.measuredOn(gpu),
      ])
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(note, style: const TextStyle(color: Look.soft, fontSize: 12.5)),
        ),
      const SizedBox(height: 8),
      Toggle(l10n.performance, on: controls.performance, onChanged: (_) => controls.togglePerformance()),
    ];
  }

  List<Widget> _sound(L10n l10n) => [
    if (_has(Setting.soundTrack)) ...[
      for (final (i, track) in _media.sound.indexed)
        Choice(
          label: trackText(l10n, track, i + 1),
          note: track.codec?.toUpperCase(),
          selected: track.selected,
          onTap: () => controls.set(Setting.soundTrack, track.id),
        ),
      if (_media.sound.isEmpty) Text(l10n.noSound, style: const TextStyle(color: Look.soft)),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: PanelButton(
          icon: Icons.add,
          label: l10n.addSound,
          onTap: () => pick(_playback.addSound, kind: FileKind.sound),
        ),
      ),
    ],
    Amount(
      label: l10n.volume,
      text: (value) => '${value.round()}%',
      value: _media.volume,
      min: 0,
      max: _media.loudest,
      step: 5,
      normal: 100,
      keys: (Act.quieter, Act.louder),
      onChanged: (value) => controls.set(Setting.volume, value),
    ),
    Toggle(l10n.muted, on: _media.muted, onChanged: (on) => controls.set(Setting.muted, on)),
    if (_has(Setting.loudest)) Toggle(l10n.boost, on: controls.boosts, onChanged: (on) => controls.boosts = on),
    if (_has(Setting.soundDelay))
      Amount(
        label: l10n.soundDelay,
        text: (value) => l10n.secondsText(_signed(value)),
        value: _media.soundDelay,
        min: -5,
        max: 5,
        step: 0.05,
        normal: 0,
        keys: (Act.soundEarlier, Act.soundLater),
        onChanged: (value) => controls.set(Setting.soundDelay, value),
      ),
  ];

  static String _signed(double value) =>
      value.abs() < 0.005 ? '0' : '${value > 0 ? '+' : '−'}${shortNumber(value.abs())}';

  List<Widget> _subtitles(L10n l10n) => [
    Choice(
      label: l10n.off,
      selected: !_media.subtitles.any((track) => track.selected),
      onTap: () => controls.set(Setting.subtitles, 'no'),
    ),
    for (final (i, track) in _media.subtitles.indexed)
      Choice(
        label: trackText(l10n, track, i + 1),
        selected: track.selected,
        onTap: () {
          controls
            ..set(Setting.subtitlesShown, true)
            ..set(Setting.subtitles, track.id);
        },
      ),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: PanelButton(
        icon: Icons.add,
        label: l10n.addSubtitles,
        onTap: () => pick(_playback.addSubtitles, kind: FileKind.subtitles),
      ),
    ),
    Amount(
      label: l10n.subtitleDelay,
      text: (value) => l10n.secondsText(_signed(value)),
      value: _media.subtitleDelay,
      min: -10,
      max: 10,
      step: 0.1,
      normal: 0,
      keys: (Act.subtitlesEarlier, Act.subtitlesLater),
      onChanged: (value) => controls.set(Setting.subtitleDelay, value),
    ),
    Amount(
      label: l10n.size,
      text: (value) => '${(100 * value).round()}%',
      value: _media.subtitleSize,
      min: 0.5,
      max: 2.5,
      step: 0.05,
      normal: 1,
      keys: (Act.subtitlesSmaller, Act.subtitlesLarger),
      onChanged: (value) => controls.set(Setting.subtitleSize, value),
    ),
    Amount(
      label: l10n.height,
      text: (value) => heightText(l10n, value),
      value: 100 - controls.subtitlePlace, // mpv counts from the top
      min: 0,
      max: 100,
      step: 1,
      normal: 0,
      keys: (Act.subtitlesLower, Act.subtitlesHigher),
      onChanged: (value) => controls.set(Setting.subtitlePlace, 100 - value),
    ),
  ];

  List<Widget> _speed(L10n l10n) => [
    Amount(
      label: l10n.speed,
      text: (value) => l10n.times(shortNumber(value)),
      value: _media.speed,
      min: 0.25,
      max: 4,
      step: 0.05,
      normal: 1,
      keys: (Act.slower, Act.faster),
      normalKey: Act.normalSpeed,
      onChanged: (value) => controls.set(Setting.speed, value),
    ),
    const SizedBox(height: 4),
    Pills(
      choices: {for (final speed in speeds) speed: shortNumber(speed)},
      selected: speeds.where((speed) => (speed - _media.speed).abs() < 0.001).firstOrNull,
      onChosen: (speed) => controls.set(Setting.speed, speed),
    ),
    Heading(l10n.oneFrame),
    PanelButtons([
      for (final (act, icon, name) in [
        (Act.frameBack, Icons.keyboard_arrow_left, l10n.previousFrame),
        (Act.frameForward, Icons.keyboard_arrow_right, l10n.nextFrame),
      ])
        PanelButton(icon: icon, label: name, onTap: () => controls.act(act)),
    ]),
    Heading(l10n.repeat),
    Toggle(l10n.repeatVideo, on: _media.repeats, onChanged: (_) => controls.act(Act.repeat)),
  ];

  List<Widget> _chapters(L10n l10n) => [
    ListenableBuilder(
      listenable: _playback.player.position,
      builder: (context, _) {
        final now = chapterAt(_media.chapters, _playback.player.position.value);
        return Column(
          children: [
            for (final (i, chapter) in _media.chapters.indexed)
              Choice(
                label: chapter.title.isEmpty ? l10n.chapter(i + 1) : chapter.title,
                note: timeText(chapter.start),
                selected: chapter == now,
                onTap: () => controls.jump(chapter.start),
              ),
          ],
        );
      },
    ),
  ];

  static const _crops = {'16:9': 16 / 9, '1.85': 1.85, '2.35': 2.35, '4:3': 4 / 3};

  List<Widget> _picture(L10n l10n) {
    final PlayerStatus(:width, :height) = _playback.status;
    return [
      Heading(l10n.aspect),
      Pills(
        choices: {null: l10n.original, for (final name in Media.aspects.keys) name: name},
        selected: _media.aspect,
        onChosen: (name) => controls.set(Setting.aspect, name ?? 'no'),
      ),
      if (width > 0 && _has(Setting.crop)) ...[
        Heading(l10n.cropBars),
        Pills(
          choices: {
            '': l10n.off,
            for (final MapEntry(key: name, value: ratio) in _crops.entries) cropTo(ratio, width, height): name,
          },
          selected: _media.crop,
          onChosen: (crop) => controls.set(Setting.crop, crop),
        ),
      ],
      const SizedBox(height: 6),
      Toggle(l10n.fillWindow, on: _media.fills, onChanged: (on) => controls.set(Setting.fill, on ? 1 : 0)),
      if (_has(Setting.rotation)) ...[
        Heading(l10n.rotation),
        Pills(
          choices: const {0: '0°', 90: '90°', 180: '180°', 270: '270°'},
          selected: _media.rotation,
          onChosen: (angle) => controls.set(Setting.rotation, angle),
        ),
      ],
      if (controls.can(Act.screenshot)) ...[
        Heading(l10n.screenshot),
        PanelButtons([
          for (final (act, name) in [(Act.screenshot, l10n.withSubtitles), (Act.screenshotFilm, l10n.filmOnly)])
            PanelButton(icon: Icons.photo_camera_outlined, label: name, onTap: () => controls.act(act)),
        ]),
      ],
    ];
  }

  List<Widget> _files(L10n l10n) => [
    const SizedBox(height: 6),
    PanelButton(icon: Icons.folder_open, label: l10n.openFile, onTap: () => pick(_playback.open)),
    const SizedBox(height: 8),
    PanelLink(onOpen: _playback.open),
    if (_media.entries.length > 1) ...[
      Heading(
        controls.can(Act.showFile) ? l10n.inFolder : l10n.opened,
        end: Row(
          children: [
            for (final (act, icon, name) in [
              (Act.previousFile, Icons.skip_previous, l10n.previousVideo),
              (Act.nextFile, Icons.skip_next, l10n.nextVideo),
            ])
              PictureButton(icon: icon, name: name, keys: act.keys.first, onTap: () => controls.act(act)),
          ],
        ),
      ),
      for (final (i, entry) in _media.entries.indexed)
        Choice(label: fileName(entry.address), selected: entry.current, onTap: () => _playback.playEntry(i)),
    ],
    if (_playback.recent.all.where((seen) => !Recent.same(seen.address, _playback.status.address!)).toList()
        case final all when all.isNotEmpty) ...[
      Heading(l10n.recentlyOpened),
      for (final seen in all.take(10))
        Choice(
          label: seen.title,
          below: placeText(seen.address, seen.title),
          note: seen.position > Duration.zero ? timeText(seen.position) : null,
          selected: false,
          onTap: () => _playback.open(seen.address),
        ),
    ],
  ];

  List<Widget> _keys(L10n l10n) => [
    for (final (name, acts) in keyGroups(l10n)) ...[
      Heading(name),
      for (final (label, keys) in acts.where((line) => line.$2.every(controls.can)))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3.5),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(label),
              Text(keys.map((act) => keyText(act.keys.first)).join('   '), style: const TextStyle(color: Look.soft)),
            ],
          ),
        ),
    ],
  ];
}

/// The keys by subject, two that belong together in one line.
List<(String, List<(String, List<Act>)>)> keyGroups(L10n l10n) => [
  (
    l10n.playback,
    [
      (l10n.playPause, [Act.playPause]),
      (l10n.jumpBy(5), [Act.back, Act.forward]),
      (l10n.jumpBy(1), [Act.backLittle, Act.forwardLittle]),
      (l10n.jumpBy(60), [Act.backFar, Act.forwardFar]),
      (l10n.oneFrame, [Act.frameBack, Act.frameForward]),
      (l10n.chapters, [Act.previousChapter, Act.nextChapter]),
      (l10n.previousNextVideo, [Act.previousFile, Act.nextFile]),
      (l10n.speed, [Act.slower, Act.faster]),
      (l10n.speedTwofold, [Act.halfSpeed, Act.doubleSpeed]),
      (l10n.speedNormal, [Act.normalSpeed]),
      (l10n.repeatVideo, [Act.repeat]),
      (l10n.repeatSection, [Act.section]),
    ],
  ),
  (
    l10n.smooth,
    [
      (l10n.onOff, [Act.smooth]),
      (l10n.performance, [Act.performance]),
    ],
  ),
  (
    l10n.sound,
    [
      (l10n.volume, [Act.quieter, Act.louder]),
      (l10n.muted, [Act.mute]),
      (l10n.nextTrack, [Act.soundTrack]),
      (l10n.soundDelay, [Act.soundEarlier, Act.soundLater]),
    ],
  ),
  (
    l10n.subtitles,
    [
      (l10n.nextTrack, [Act.subtitles]),
      (l10n.onOff, [Act.subtitlesShown]),
      (l10n.subtitleDelay, [Act.subtitlesEarlier, Act.subtitlesLater]),
      (l10n.size, [Act.subtitlesSmaller, Act.subtitlesLarger]),
      (l10n.height, [Act.subtitlesHigher, Act.subtitlesLower]),
    ],
  ),
  (
    l10n.picture,
    [
      (l10n.fullScreen, [Act.fullScreen]),
      (l10n.smallWindow, [Act.smallWindow]),
      (l10n.windowOnTop, [Act.onTop]),
      (l10n.aspect, [Act.aspect]),
      (l10n.fillWindow, [Act.fill]),
      (l10n.screenshot, [Act.screenshot]),
      (l10n.screenshotFilm, [Act.screenshotFilm]),
      (l10n.copyPicture, [Act.copyPicture]),
    ],
  ),
  (
    l10n.videos,
    [
      (l10n.openFile, [Act.open]),
      (l10n.openCopied, [Act.paste]),
      (l10n.showInFolder, [Act.showFile]),
      (l10n.fileDetails, [Act.details]),
      (l10n.closeVideo, [Act.close]),
      (l10n.keys, [Act.showKeys]),
      (l10n.leave, [Act.leave]),
    ],
  ),
];

/// Takes the link to a video.
class PanelLink extends StatelessWidget {
  final ValueChanged<String> onOpen;
  const PanelLink({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) => TextField(
    style: const TextStyle(fontSize: 13.5),
    decoration: InputDecoration(
      isDense: true,
      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
        borderSide: BorderSide(color: Look.edge),
      ),
      prefixIcon: const Icon(Icons.link, size: 18),
      hintText: L10n.of(context).linkHint,
    ),
    onSubmitted: (link) {
      if (link.trim() case final address when address.isNotEmpty) onOpen(address);
    },
  );
}

/// What the file is. The film is asked once, when this opens or another one begins.
class _Details extends StatefulWidget {
  final Playback playback;
  const _Details({required this.playback});

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  String? _address;
  FileFacts _facts = const FileFacts();

  Future<void> _ask(String address) async {
    final values = {
      for (final name in FileFacts.properties) name: await widget.playback.player.command(['get_property', name]),
    };
    if (mounted && address == _address) setState(() => _facts = FileFacts.of(values));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final address = widget.playback.status.address!;
    if (address != _address) _ask(_address = address);
    final FileFacts(:size, :duration, :container, :bitrate, :video, :sound) = _facts;
    final rows = [
      (l10n.fileName, fileName(address)),
      if (folderOf(address) case final folder when folder.isNotEmpty) (l10n.folder, folder),
      if (size != null) (l10n.size, bytesText(l10n, size)),
      if (duration != null) (l10n.length, timeText(duration)),
      if (container != null) (l10n.container, container.toUpperCase()),
      if (video != null)
        (
          l10n.video,
          [
            if (video.codec.isNotEmpty) video.codec,
            '${video.width} × ${video.height}',
            if (video.fps > 0) l10n.fps(shortNumber(video.fps)),
            ?video.hdr,
          ].join('  ·  '),
        ),
      if (sound != null)
        (l10n.sound, '${sound.codec}  ·  ${l10n.channels(sound.channels)}  ·  ${shortNumber(sound.rate / 1000)} kHz'),
      if (bitrate != null) (l10n.bitrate, '${(bitrate / 1e6).toStringAsFixed(1)} Mbit/s'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (name, text) in rows)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(color: Look.soft, fontSize: 12)),
                Text(text, style: const TextStyle(fontFeatures: Look.figures)),
              ],
            ),
          ),
      ],
    );
  }
}

String? _timeOf(L10n l10n, Playback playback, String level) => switch (playback.speeds?.levels[level]) {
  final speed? => l10n.milliseconds(speed.meanMs.toStringAsFixed(1)),
  null => null,
};

/// A level, and its time if it is known.
String? _aboutLevel(L10n l10n, Playback playback, String? level) =>
    level == null ? null : [levelLabel(l10n, level), ?_timeOf(l10n, playback, level)].join('  ·  ');

/// All levels of the network, behind one line as long as none of them is chosen.
class _ByHand extends StatefulWidget {
  final Playback playback;
  const _ByHand(this.playback);

  @override
  State<_ByHand> createState() => _ByHandState();
}

class _ByHandState extends State<_ByHand> {
  late bool _open = widget.playback.byHand != null;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final playback = widget.playback;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Choice(
          label: l10n.byHand,
          below: _open ? null : _aboutLevel(l10n, playback, playback.byHand),
          selected: playback.byHand != null,
          end: Named(
            name: l10n.allLevels,
            child: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, color: Look.soft),
          ),
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open)
          for (final level in playback.levels?.all ?? const <String>[])
            Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Choice(
                label: levelLabel(l10n, level),
                note: playback.keepsUp(level) == false ? l10n.tooSlow : _timeOf(l10n, playback, level),
                selected: playback.byHand == level,
                onTap: () => playback.byHand = level,
              ),
            ),
      ],
    );
  }
}
