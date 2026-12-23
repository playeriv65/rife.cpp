import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/playback.dart';
import '../../state/preferences.dart';
import '../labels.dart';
import 'about.dart';
import 'link_field.dart';

/// The page before a video is open.
class Welcome extends StatefulWidget {
  final Playback playback;
  final Preferences preferences;

  /// Whether a file is being dragged over the window.
  final bool highlighted;
  final VoidCallback onPick;
  const Welcome({
    super.key,
    required this.playback,
    required this.preferences,
    required this.highlighted,
    required this.onPick,
  });

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  static const _languages = {'en': 'English', 'zh': '中文'};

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
                    Text(l10n.dropVideo, style: textTheme.headlineSmall),
                    const SizedBox(height: 28),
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
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                    child: Center(child: _speed(l10n)),
                  ),
                ),
                TextButton(
                  onPressed: () => showAbout(context, demo: widget.playback.demo != null),
                  child: Text(l10n.about),
                ),
                for (final MapEntry(key: code, value: name) in _languages.entries)
                  if (code != l10n.localeName)
                    TextButton(onPressed: () => widget.preferences.chosenLanguage = code, child: Text(name)),
              ],
            ),
          ),
        ],
      ),
    );
  }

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
    final [hd, uhd] = [test.recommended(1920 * 1080), test.recommended(3840 * 2160)];
    if (hd == null || uhd == null) return const SizedBox.shrink();
    return Text(l10n.suits(qualityLabel(l10n, hd), qualityLabel(l10n, uhd)), textAlign: TextAlign.center);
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
