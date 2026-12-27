import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// What is said of something that the speed test times.
enum Sign { unknown, waiting, running, yes, no }

/// Green for what keeps up, light or dark.
Color goodColor(ThemeData theme) =>
    theme.brightness == Brightness.dark ? const Color(0xFF7FD49A) : const Color(0xFF1B7A3D);

/// A pale dot while it waits, a turning circle while it is timed, then a check or a cross that grows out of it.
/// Nothing moves where the system asks for that.
class TimingSign extends StatelessWidget {
  static const change = Duration(milliseconds: 250);

  final Sign sign;
  final double size;

  /// Known from something else, not from a time of its own.
  final bool pale;

  /// For those who do not see it.
  final String label;
  const TimingSign(this.sign, {super.key, required this.size, this.pale = false, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final colors = theme.colorScheme;
    Widget icon(IconData icon, Color color) =>
        Icon(icon, size: size, color: pale ? color.withValues(alpha: 0.45) : color);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: AnimatedSwitcher(
          duration: still ? Duration.zero : change,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: animation.drive(Tween(begin: 0.3, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack))),
              child: child,
            ),
          ),
          child: Center(
            key: ValueKey((sign, pale)),
            child: switch (sign) {
              Sign.unknown => Text('–', style: TextStyle(color: colors.outline, height: 1)),
              Sign.waiting => Container(
                width: size / 3,
                height: size / 3,
                decoration: BoxDecoration(color: colors.outlineVariant, shape: BoxShape.circle),
              ),
              Sign.running when still => icon(Icons.more_horiz, colors.primary),
              Sign.running => SizedBox.square(
                dimension: size * 0.75,
                child: CircularProgressIndicator(strokeWidth: size / 9),
              ),
              Sign.yes => icon(Icons.check_circle, goodColor(theme)),
              Sign.no => icon(Icons.cancel, colors.error),
            },
          ),
        ),
      ),
    );
  }
}

/// Something that takes room only while it is [open]: it closes and opens sideways. The change of the last sign, which
/// leads to that, is seen first.
class Folded extends StatelessWidget {
  final bool open;
  final Widget child;
  const Folded({super.key, required this.open, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(end: open ? 1.0 : 0.0),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change * 2,
    curve: const Interval(0.5, 1, curve: Curves.easeInOut),
    builder: (context, share, child) => share == 0
        ? const SizedBox.shrink()
        : ClipRect(
            child: Align(
              widthFactor: share,
              // The child keeps its width while its place gets narrower
              child: OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                fit: OverflowBoxFit.deferToChild,
                child: Opacity(opacity: share, child: child),
              ),
            ),
          ),
    child: child,
  );
}

/// A name with one sign for all that belongs to it, together in a frame of the sign's colour; only the name as long as they differ, in the same place.
class Verdict extends StatelessWidget {
  static const side = 5.0, _gap = 4.0, _sign = 16.0;

  /// What it takes beside the name.
  static const around = 2 * side + _gap + _sign;

  final String text;
  final bool? keepsUp;
  final TextStyle style;
  final String Function(bool keepsUp) label;
  const Verdict(this.text, this.keepsUp, {super.key, required this.style, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = keepsUp == false ? theme.colorScheme.error : goodColor(theme);
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change * 2,
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: side - 1), // and the line around it
      decoration: BoxDecoration(
        color: color.withValues(alpha: keepsUp == null ? 0 : 0.14),
        border: Border.all(color: color.withValues(alpha: keepsUp == null ? 0 : 1)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: style, maxLines: 1),
          Folded(
            open: keepsUp != null,
            child: Padding(
              padding: const EdgeInsets.only(left: _gap),
              child: switch (keepsUp) {
                null => const SizedBox.square(dimension: _sign),
                final keepsUp => Tooltip(
                  message: label(keepsUp),
                  excludeFromSemantics: true,
                  child: Semantics(
                    container: true,
                    child: TimingSign(keepsUp ? Sign.yes : Sign.no, size: _sign, label: label(keepsUp)),
                  ),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}
