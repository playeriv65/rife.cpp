import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../room.dart';
import 'key_names.dart';
import 'on_picture.dart';
import 'path_text.dart';

/// The looks of everything on the picture: always dark, whatever is around it.
abstract final class Look {
  static const text = Color(0xFFF2F2F2);
  static const soft = Color(0xFFB0B0B0);
  static const card = Color(0xF0161616);
  static const edge = Color(0x1FFFFFFF);
  static const raised = Color(0x1AFFFFFF);
  static const accent = Color(0xFF7DABFF);
  static const onAccent = Color(0xFF05204F);
  static const radius = 14.0;
  static const _button = 40.0, finger = 48.0;
  static double button(BuildContext context) => height(context, _button);

  /// Of something that is pressed: [mouse] high, and what a finger needs on a phone.
  static double height(BuildContext context, double mouse) => PictureScope.onPhone(context) ? finger : mouse;
  static const figures = [FontFeature.tabularFigures()];
}

/// Says [name] and the key for it when the mouse rests on [child].
class Named extends StatelessWidget {
  final String name;

  /// As mpv calls it.
  final String? keys;

  /// Always under the child, because what the child changes stands above it.
  final bool below;
  final Widget child;
  const Named({super.key, required this.name, this.keys, this.below = false, required this.child});

  @override
  Widget build(BuildContext context) => RawTooltip(
    semanticsTooltip: name,
    hoverDelay: const Duration(milliseconds: 400),
    dismissDelay: Duration.zero,
    triggerMode: TooltipTriggerMode.manual,
    ignorePointer: true,
    positionDelegate: (place) {
      const gap = 8.0;
      final TooltipPositionContext(:target, :targetSize, :tooltipSize, :overlaySize) = place;
      final above = target.dy - targetSize.height / 2 - tooltipSize.height - gap;
      return Offset(
        (target.dx - tooltipSize.width / 2).clamp(gap, overlaySize.width - tooltipSize.width - gap),
        !below && above > gap && target.dy > overlaySize.height / 2 ? above : target.dy + targetSize.height / 2 + gap,
      );
    },
    tooltipBuilder: (context, _) => OnPicture(
      layer: Layer.tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Look.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Look.edge),
        ),
        child: Text.rich(
          TextSpan(
            text: name,
            children: [
              if (keys case final keys?)
                TextSpan(
                  text: '   ${keyText(keys)}',
                  style: const TextStyle(color: Look.soft),
                ),
            ],
          ),
          style: const TextStyle(color: Look.text, fontSize: 12.5),
        ),
      ),
    ),
    child: child,
  );
}

/// A round button on the picture with its name and [keys] as a tooltip.
class PictureButton extends StatefulWidget {
  final IconData? icon;

  /// Beside the icon or instead of it.
  final String? label;
  final String name;
  final String? keys;
  final bool selected;
  final Color? color;
  final VoidCallback? onTap;
  const PictureButton({
    super.key,
    this.icon,
    this.label,
    required this.name,
    this.keys,
    this.selected = false,
    this.color,
    required this.onTap,
  });

  @override
  State<PictureButton> createState() => _PictureButtonState();
}

class _PictureButtonState extends State<PictureButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final PictureButton(:icon, :label, :name, :keys, :selected, :onTap) = widget;
    final color = onTap == null
        ? Look.soft.withValues(alpha: 0.4)
        : selected
        ? Look.accent
        : widget.color ?? Look.text;
    final size = Look.button(context);
    return Named(
      name: name,
      keys: keys,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        child: MouseRegion(
          cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minWidth: size, minHeight: size),
              padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 10),
              decoration: BoxDecoration(
                color: _hovered && onTap != null
                    ? const Color(0x2EFFFFFF)
                    : selected
                    ? Look.accent.withValues(alpha: 0.16)
                    : null,
                borderRadius: BorderRadius.circular(size / 2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 7,
                children: [
                  if (icon != null) Icon(icon, size: 22, color: color),
                  if (label != null)
                    Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: Look.figures,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Buttons that belong together, on one ground.
class ButtonGroup extends StatelessWidget {
  final List<Widget> children;
  const ButtonGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      color: const Color(0x99161616),
      borderRadius: BorderRadius.circular(Look.button(context) / 2 + 2),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}

/// The name of a group of controls in a panel.
class Heading extends StatelessWidget {
  final String text;
  final Widget? end;
  const Heading(this.text, {super.key, this.end});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Row(
      children: [
        Expanded(
          child: Text(text, style: const TextStyle(color: Look.soft, fontSize: 12.5)),
        ),
        ?end,
      ],
    ),
  );
}

/// One of several things, of which one is selected.
class Choice extends StatelessWidget {
  final String label;

  /// Where it is, in small letters under the label.
  final String? below;
  final String? tag;
  final String? note;
  final bool selected;
  final Widget? end;
  final VoidCallback onTap;
  const Choice({
    super.key,
    required this.label,
    this.below,
    this.tag,
    this.note,
    required this.selected,
    this.end,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: InkWell(
      canRequestFocus: false,
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: BoxConstraints(minHeight: Look.height(context, 36)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Look.accent.withValues(alpha: 0.16) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: label,
                      children: [
                        if (tag != null)
                          TextSpan(
                            text: '   $tag',
                            style: const TextStyle(color: Look.accent, fontSize: 11.5),
                          ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: selected ? Look.accent : Look.text),
                  ),
                  if (below != null) PathText(below!, style: const TextStyle(color: Look.soft, fontSize: 11.5)),
                ],
              ),
            ),
            if (note != null)
              Text(
                note!,
                style: const TextStyle(color: Look.soft, fontSize: 12.5, fontFeatures: Look.figures),
              ),
            ?end,
          ],
        ),
      ),
    ),
  );
}

/// Few short choices beside each other.
class Pills<T> extends StatelessWidget {
  final Map<T, String> choices;
  final T? selected;
  final ValueChanged<T> onChosen;
  const Pills({super.key, required this.choices, required this.selected, required this.onChosen});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: PictureScope.onPhone(context) ? 0 : 6,
    children: [
      for (final MapEntry(key: value, value: label) in choices.entries)
        Semantics(
          button: true,
          selected: value == selected,
          child: InkWell(
            canRequestFocus: false,
            onTap: () => onChosen(value),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              constraints: BoxConstraints(minWidth: 36, minHeight: PictureScope.onPhone(context) ? 40 : 34),
              margin: EdgeInsets.symmetric(vertical: PictureScope.onPhone(context) ? 4 : 0),
              padding: EdgeInsets.symmetric(horizontal: 9, vertical: PictureScope.onPhone(context) ? 10 : 7),
              decoration: BoxDecoration(
                color: value == selected ? Look.accent : Look.raised,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: value == selected ? Look.onAccent : Look.text,
                  fontWeight: value == selected ? FontWeight.w600 : null,
                  fontFeatures: Look.figures,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Something that is on or off.
class Toggle extends StatelessWidget {
  final String label;
  final bool on;
  final ValueChanged<bool> onChanged;
  const Toggle(this.label, {super.key, required this.on, required this.onChanged});

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      canRequestFocus: false,
      onTap: () => onChanged(!on),
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: Look.height(context, 40)),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            ExcludeFocus(
              child: Transform.scale(
                scale: 0.8,
                alignment: Alignment.centerRight,
                child: Switch(value: on, onChanged: onChanged),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A number with a slider, buttons for small steps, and a way back to [normal].
class Amount extends StatelessWidget {
  final String label;
  final String Function(double value) text;
  final double value;
  final double min;
  final double max;
  final double step;
  final double normal;

  /// The keys that make it less and more, and [normal].
  final (Act, Act)? keys;
  final Act? normalKey;
  final ValueChanged<double> onChanged;
  const Amount({
    super.key,
    required this.label,
    required this.text,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.normal,
    this.keys,
    this.normalKey,
    required this.onChanged,
  });

  void _to(double wanted) => onChanged(((wanted / step).round() * step).clamp(min, max).toDouble());

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final changed = (value - normal).abs() > step / 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: PictureScope.onPhone(context) ? 34 : 26,
            child: Row(
              children: [
                Expanded(child: Text(label)),
                if (changed) _Small(Icons.restart_alt, l10n.reset, normalKey, () => onChanged(normal)),
                const SizedBox(width: 6),
                Text(
                  text(value),
                  style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: Look.figures),
                ),
              ],
            ),
          ),
        ),
        Row(
          children: [
            _Small(Icons.remove, l10n.less(label), keys?.$1, () => _to(value - step), side: Alignment.centerLeft),
            Expanded(
              child: ThinSlider(value: value, min: min, max: max, label: label, filled: min >= 0, onChanged: _to),
            ),
            _Small(Icons.add, l10n.more(label), keys?.$2, () => _to(value + step), side: Alignment.centerRight),
          ],
        ),
      ],
    );
  }
}

class _Small extends StatelessWidget {
  final IconData icon;
  final String name;
  final Act? act;
  final VoidCallback onTap;

  /// Where the sign is in the room for a finger.
  final Alignment side;
  const _Small(this.icon, this.name, this.act, this.onTap, {this.side = Alignment.center});

  @override
  Widget build(BuildContext context) => Named(
    name: name,
    keys: act?.keys.first,
    below: true,
    child: InkResponse(
      canRequestFocus: false,
      radius: 16,
      onTap: onTap,
      child: Container(
        width: Look.height(context, 28),
        height: Look.height(context, 28),
        padding: const EdgeInsets.all(5),
        alignment: side,
        child: Icon(icon, size: 18, color: Look.soft, semanticLabel: name),
      ),
    ),
  );
}

class ThinSlider extends StatelessWidget {
  final double value;
  final double min;
  final double max;
  final String label;
  final ValueChanged<double> onChanged;

  /// Whether the part below the value has a colour; not where 0 is in the middle.
  final bool filled;
  const ThinSlider({
    super.key,
    required this.value,
    this.min = 0,
    required this.max,
    required this.label,
    this.filled = true,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SliderTheme(
    data: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: filled ? Look.accent : const Color(0x40FFFFFF),
      inactiveTrackColor: const Color(0x40FFFFFF),
      thumbColor: Look.text,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6, elevation: 0, pressedElevation: 0),
      trackShape: const RoundedRectSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.never,
    ),
    child: ExcludeFocus(
      child: Semantics(
        label: label,
        child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
      ),
    ),
  );
}

/// A button with a text in a panel.
class PanelButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const PanelButton({super.key, required this.icon, required this.label, required this.onTap});

  /// Beside the text: its edges, the icon and the gap between them.
  static const around = 2 * 14 + 18 + 8.0;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: TextButton.icon(
      style: TextButton.styleFrom(
        backgroundColor: Look.raised,
        foregroundColor: Look.text,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
    ),
  );
}

/// Buttons of the same width beside each other, or below each other where a word has no room.
class PanelButtons extends StatelessWidget {
  final List<PanelButton> buttons;
  const PanelButtons(this.buttons, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final words = [for (final button in buttons) ...button.label.split(' ')];
      final least = widthOf(context, words, Theme.of(context).textTheme.labelLarge) + PanelButton.around;
      return constraints.maxWidth < buttons.length * (least + _gap) - _gap
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: _gap, children: buttons)
          : Row(
              spacing: _gap,
              children: [for (final button in buttons) Expanded(child: button)],
            );
    },
  );
  static const _gap = 6.0;
}
