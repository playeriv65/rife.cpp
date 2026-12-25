import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../ports/rife.dart';
import '../../model/smoothing.dart';
import '../../state/devices.dart';
import '../../state/playback.dart';
import '../../state/recent.dart';
import '../labels.dart';
import 'link_field.dart';
import 'path_text.dart';

/// The page before a video is open.
class Welcome extends StatefulWidget {
  final Playback playback;

  /// Whether a file is being dragged over the window.
  final bool highlighted;

  /// See [PanelApp.browser].
  final bool browser;
  final Devices devices;

  /// See [PanelApp.onDownloads].
  final VoidCallback? onDownloads;
  final VoidCallback onPick;
  const Welcome({
    super.key,
    required this.playback,
    required this.highlighted,
    required this.browser,
    required this.devices,
    required this.onDownloads,
    required this.onPick,
  });

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  bool _linking = false;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    const padding = WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 24, vertical: 18));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      color: widget.highlighted ? colorScheme.primaryContainer : colorScheme.surface,
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    const CustomPaint(size: Size.square(88), painter: _Mark()),
                    const SizedBox(height: 28),
                    if (widget.playback.handheld == null) ...[
                      Text(l10n.dropVideo, style: textTheme.headlineSmall),
                      if (widget.browser) ...[
                        const SizedBox(height: 8),
                        Text(l10n.staysHere, style: TextStyle(color: colorScheme.onSurfaceVariant)),
                      ],
                      const SizedBox(height: 28),
                    ],
                    if (_linking)
                      SizedBox(
                        width: 480,
                        child: LinkField(onOpen: widget.playback.open, onClose: () => setState(() => _linking = false)),
                      )
                    else
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.icon(
                            style: const ButtonStyle(padding: padding),
                            onPressed: widget.onPick,
                            icon: const Icon(Icons.folder_open),
                            label: Text(l10n.openFile),
                          ),
                          OutlinedButton.icon(
                            style: const ButtonStyle(padding: padding),
                            onPressed: () => setState(() => _linking = true),
                            icon: const Icon(Icons.link),
                            label: Text(l10n.openLink),
                          ),
                          if (widget.playback.demo != null)
                            OutlinedButton.icon(
                              style: const ButtonStyle(padding: padding),
                              onPressed: widget.playback.openDemo,
                              icon: const Icon(Icons.vertical_split),
                              label: Text(l10n.playDemo),
                            ),
                        ],
                      ),
                    if (widget.playback.recent.all case final all when all.isNotEmpty) ...[
                      const SizedBox(height: 40),
                      SizedBox(
                        width: 560,
                        child: _Recent(playback: widget.playback, seen: all.take(5).toList()),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          ListenableBuilder(listenable: widget.devices, builder: (context, _) => _noWebGpu(l10n)),
          SizedBox(
            height: 40,
            child: DefaultTextStyle.merge(
              style: TextStyle(color: colorScheme.onSurfaceVariant),
              child: Center(child: _speed(l10n)),
            ),
          ),
        ],
      ),
    );
  }

  /// Nothing to find out by a film: a browser without WebGPU never makes new frames, the program does.
  Widget _noWebGpu(L10n l10n) => switch ((widget.devices.failure, widget.onDownloads)) {
    (RifeException(code: 'no_webgpu'), final onDownloads?) => Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Text(l10n.errorNoWebGpu, textAlign: TextAlign.center),
        TextButton(onPressed: onDownloads, child: Text(l10n.download)),
      ],
    ),
    _ => const SizedBox.shrink(),
  };

  /// The speed test, and later what it found.
  Widget _speed(L10n l10n) {
    final test = widget.playback.speedTest;
    if (test.wrong case final wrong?) return Text(errorText(l10n, wrong), textAlign: TextAlign.center);
    if (test.progress case final progress?) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Flexible(child: Text(l10n.speedTest, overflow: TextOverflow.ellipsis)),
          SizedBox(
            width: 120,
            child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(2)),
          ),
          TextButton(onPressed: test.end, child: Text(l10n.skip)),
        ],
      );
    }
    final sizes = test.sizes;
    if (sizes.isEmpty) return const SizedBox.shrink();
    final [hd, uhd] = [
      for (final size in [sizes.first, sizes.last]) levelLabel(l10n, size.of(Preset.quality)),
    ];
    return Text(l10n.suits(hd, uhd), textAlign: TextAlign.center);
  }
}

/// The videos that were played last, each with how far.
class _Recent extends StatelessWidget {
  final Playback playback;
  final List<Seen> seen;
  const _Recent({required this.playback, required this.seen});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12, bottom: 6),
          child: Text(l10n.recentlyOpened, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
        ),
        for (final (:address, :title, :position, :duration) in seen)
          InkWell(
            onTap: () => playback.open(address),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 2, 5),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        PathText(
                          placeText(address, title),
                          style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (position > Duration.zero) ...[
                    SizedBox(
                      width: 72,
                      child: LinearProgressIndicator(
                        value: position.inSeconds / duration.inSeconds,
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(
                        timeText(position),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                  IconButton(
                    onPressed: () => playback.forget(address),
                    tooltip: l10n.remove,
                    icon: const Icon(Icons.close, size: 16),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The three frames of the icon (icon/icon.svg) without its background.
class _Mark extends CustomPainter {
  const _Mark();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / 10)
      ..translate(-4, -3);
    final white = Paint()..color = Colors.white;
    void shape(Paint paint, List<Offset> points) => canvas.drawPath(Path()..addPolygon(points, true), paint);
    shape(white, const [Offset(4, 2), Offset(6, 3.2), Offset(6, 12.8), Offset(4, 14)]);
    shape(Paint()..color = const Color(0xFFFFC145), const [
      Offset(7, 3.8),
      Offset(9, 5),
      Offset(9, 11),
      Offset(7, 12.2),
    ]);
    shape(white, const [Offset(10, 5.6), Offset(14, 8), Offset(10, 10.4)]);
  }

  @override
  bool shouldRepaint(_Mark old) => false;
}
