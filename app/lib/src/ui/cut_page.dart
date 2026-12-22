import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';
import '../state/frame_player.dart';
import '../state/job_queue.dart';
import 'frame_view.dart';
import 'labels.dart';

/// Chooses the part of a video to keep, with a picture of the end that is being moved.
class CutPage extends StatefulWidget {
  final Rife rife;
  final RifeAction action;
  final XFile input;
  final VoidCallback onClose;
  final void Function(Job) onCut;
  const CutPage({
    super.key,
    required this.rife,
    required this.action,
    required this.input,
    required this.onClose,
    required this.onCut,
  });

  @override
  State<CutPage> createState() => _CutPageState();
}

class _CutPageState extends State<CutPage> {
  FramePlayer? _player;
  RifeException? _error;

  /// The first frame that is kept and the first one after it that is not.
  int _start = 0;
  int _end = 0;
  bool _movesEnd = false;

  /// What the program would do with the current range; null while it is asked.
  ({Duration encoded, Duration keyFrame})? _plan;
  Timer? _planTimer;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final info = await widget.rife.probe(widget.input.path);
      if (!mounted) return;
      setState(() {
        _player = FramePlayer(widget.rife, [(path: widget.input.path, info: info, slowdown: 1)]);
        _end = _player!.length;
      });
      await _askPlan();
    } on RifeException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Map<String, Object> get _range => {
    'start_s': _player!.timeOf(_start).asSeconds,
    'end_s': _player!.timeOf(_end).asSeconds,
  };

  void _setRange(int start, int end) {
    final length = _player!.length;
    start = start.clamp(0, length - 1);
    end = end.clamp(start + 1, length);
    if (start == _start && end == _end) return;
    setState(() {
      _movesEnd = start == _start;
      _start = start;
      _end = end;
      _plan = null;
    });
    unawaited(_player!.seek(_movesEnd ? end - 1 : start));
    _planTimer?.cancel();
    _planTimer = Timer(const Duration(milliseconds: 300), _askPlan);
  }

  void _step(int frames) => _movesEnd ? _setRange(_start, _end + frames) : _setRange(_start + frames, _end);

  Future<void> _askPlan() async {
    final (start, end) = (_start, _end);
    try {
      final plan = await widget.rife.run('video.cut', {'input': widget.input.path, ..._range}, dryRun: true);
      if (!mounted || (start, end) != (_start, _end)) return;
      setState(
        () => _plan = (encoded: seconds(plan['encoded_s'] as num), keyFrame: seconds(plan['key_frame_s'] as num)),
      );
    } on RifeException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _planTimer?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final player = _player;
    String time(int position) => timeText(player!.timeOf(position), fraction: true);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          spacing: 8,
          children: [
            Expanded(child: player == null ? const SizedBox.shrink() : FrameView(player: player)),
            if (player != null) ...[
              RangeSlider(
                max: player.length.toDouble(),
                values: RangeValues(_start.toDouble(), _end.toDouble()),
                onChanged: (range) => _setRange(range.start.round(), range.end.round()),
              ),
              Row(
                children: [
                  Text(time(_start)),
                  IconButton(
                    tooltip: l10n.previousFrame,
                    icon: const Icon(Icons.skip_previous),
                    onPressed: () => _step(-1),
                  ),
                  Expanded(
                    child: Text(timeText(player.timeOf(_end - _start), fraction: true), textAlign: TextAlign.center),
                  ),
                  IconButton(tooltip: l10n.nextFrame, icon: const Icon(Icons.skip_next), onPressed: () => _step(1)),
                  Text(time(_end)),
                ],
              ),
            ],
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_error case final error?)
                        Text(errorText(l10n, error), style: TextStyle(color: Theme.of(context).colorScheme.error))
                      else if (_plan case (:final encoded, :final keyFrame))
                        if (encoded == Duration.zero)
                          Text(l10n.cutLossless)
                        else ...[
                          Text(l10n.cutEncodes(shortNumber(encoded.asSeconds))),
                          TextButton(
                            onPressed: () => _setRange((keyFrame.asSeconds * player!.fps).round(), _end),
                            child: Text(l10n.cutFromKeyFrame(timeText(keyFrame, fraction: true))),
                          ),
                        ],
                    ],
                  ),
                ),
                TextButton(onPressed: widget.onClose, child: Text(l10n.close)),
                FilledButton(
                  onPressed: player == null ? null : () => widget.onCut(Job(widget.action, widget.input, _range)),
                  child: Text(l10n.cut),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
