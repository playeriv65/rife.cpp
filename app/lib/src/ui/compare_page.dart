import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../ports/rife.dart';
import '../state/frame_player.dart';
import 'drop_area.dart';
import 'frame_view.dart';
import 'labels.dart';
import 'report.dart';

/// Two videos to compare; the result plays [slowdown] times slower than the original.
class Comparison {
  final XFile? original;
  final XFile? result;
  final double slowdown;
  const Comparison({this.original, this.result, this.slowdown = 1});

  Comparison withOriginal(XFile file) => Comparison(original: file, result: result);
  Comparison withResult(XFile file) => Comparison(original: original, result: file);
}

class ComparePage extends StatelessWidget {
  final Rife rife;
  final Comparison comparison;
  final bool highlighted;
  final VoidCallback onPickOriginal;
  final VoidCallback onPickResult;
  final VoidCallback onClose;
  const ComparePage({
    super.key,
    required this.rife,
    required this.comparison,
    required this.highlighted,
    required this.onPickOriginal,
    required this.onPickResult,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    if (comparison case Comparison(:final original?, :final result?, :final slowdown)) {
      return _Viewer(
        key: ObjectKey(comparison),
        rife: rife,
        original: original,
        result: result,
        slowdown: slowdown,
        onClose: onClose,
      );
    }
    return Row(
      spacing: 16,
      children: [
        for (final (file, label, onPick) in [
          (comparison.original, l10n.original, onPickOriginal),
          (comparison.result, l10n.result, onPickResult),
        ])
          Expanded(
            child: DropArea(
              label: file == null ? label : '$label\n${file.name}',
              button: l10n.chooseFile,
              highlighted: highlighted,
              onPick: onPick,
            ),
          ),
      ],
    );
  }
}

class _Viewer extends StatefulWidget {
  final Rife rife;
  final XFile original;
  final XFile result;
  final double slowdown;
  final VoidCallback onClose;
  const _Viewer({
    super.key,
    required this.rife,
    required this.original,
    required this.result,
    required this.slowdown,
    required this.onClose,
  });

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  FramePlayer? _player;
  RifeException? _error;
  bool _sideBySide = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final _Viewer(:rife, :original, :result) = widget;
      final infos = await Future.wait([rife.probe(original.path), rife.probe(result.path)]);
      if (!mounted) return;
      final clips = [
        (path: original.path, info: infos[0], slowdown: widget.slowdown),
        (path: result.path, info: infos[1], slowdown: 1.0),
      ];
      // Files dropped together come in any order; the result has more frames.
      final player = FramePlayer(rife, infos[0].fps > infos[1].fps ? clips.reversed.toList() : clips);
      player.addListener(() {
        if (player.error case final error?) _offerReport(error);
      });
      setState(() => _player = player);
    } on RifeException catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      _offerReport(e);
    }
  }

  void _offerReport(RifeException error) =>
      ReportDialogs.of(context)?.failed(error.code, errorText(L10n.of(context), error));

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final close = IconButton(tooltip: l10n.close, icon: const Icon(Icons.close), onPressed: widget.onClose);
    final player = _player;
    if (player == null) {
      return switch (_error) {
        final error? => Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [Text(errorText(l10n, error)), ReportButton(error.code), close],
        ),
        null => const SizedBox.shrink(),
      };
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () => player.playing ? player.pause() : player.play(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => player.step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => player.step(1),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            spacing: 8,
            children: [
              Expanded(
                child: FrameView(
                  player: player,
                  sideBySide: _sideBySide,
                  captions: [for (final clip in player.clips) l10n.fps(shortNumber(clip.info.fps / clip.slowdown))],
                ),
              ),
              // Large letters in a small window need more than there is
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
                child: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: player,
                    builder: (context, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Slider(
                          max: (player.length - 1).toDouble(),
                          value: player.position.toDouble(),
                          onChanged: (value) {
                            player.pause();
                            player.seek(value.round());
                          },
                        ),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.previousFrame,
                                  icon: const Icon(Icons.skip_previous),
                                  onPressed: () => player.step(-1),
                                ),
                                IconButton(
                                  tooltip: player.playing ? l10n.pause : l10n.play,
                                  icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
                                  onPressed: player.playing ? player.pause : player.play,
                                ),
                                IconButton(
                                  tooltip: l10n.nextFrame,
                                  icon: const Icon(Icons.skip_next),
                                  onPressed: () => player.step(1),
                                ),
                                const SizedBox(width: 8),
                                Text(timeText(player.timeOf(player.position), fraction: true)),
                              ],
                            ),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                SegmentedButton(
                                  showSelectedIcon: false,
                                  segments: [
                                    for (final (speed, label) in const [(1.0, '1×'), (0.5, '½×'), (0.25, '¼×')])
                                      ButtonSegment(value: speed, label: Text(label)),
                                  ],
                                  selected: {player.speed},
                                  onSelectionChanged: (speeds) => player.speed = speeds.single,
                                ),
                                SegmentedButton(
                                  showSelectedIcon: false,
                                  segments: [
                                    ButtonSegment(value: false, icon: const Icon(Icons.compare), tooltip: l10n.divider),
                                    ButtonSegment(
                                      value: true,
                                      icon: const Icon(Icons.view_column),
                                      tooltip: l10n.sideBySide,
                                    ),
                                  ],
                                  selected: {_sideBySide},
                                  onSelectionChanged: (modes) => setState(() => _sideBySide = modes.single),
                                ),
                                close,
                              ],
                            ),
                          ],
                        ),
                        if (player.error case final error?) ...[
                          Text(errorText(l10n, error), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                          ReportButton(error.code),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
