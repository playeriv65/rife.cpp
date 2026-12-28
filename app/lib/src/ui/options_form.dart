import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../state/options.dart';
import 'labels.dart';
import 'room.dart';

/// The parameters of an action, with buttons for the values the program names.
class OptionsForm extends StatefulWidget {
  final Options options;
  const OptionsForm({super.key, required this.options});

  @override
  State<OptionsForm> createState() => _OptionsFormState();
}

class _OptionsFormState extends State<OptionsForm> {
  Options get _options => widget.options;

  Widget _choices(Param param) {
    final l10n = L10n.of(context);
    final values = _options.values(param);
    final screen = View.of(context).display.refreshRate.round();
    return Wrap(
      spacing: 8,
      runSpacing: lineGap(context, 8),
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (value, label) in [
          if (param.defaultValue == null) (null, valueLabel(l10n, _options, param, null)),
          for (final value in values) (value, valueLabel(l10n, _options, param, value)),
          if (param.name == 'fps' && screen > 120 && !values.contains('120'))
            ('120', valueLabel(l10n, _options, param, '120')),
          if (param.name == 'fps' && screen > 0 && !values.contains('$screen')) ('$screen', l10n.screenFps(screen)),
        ])
          ChoiceChip(
            label: chipText(label),
            selected: _options[param.name] == value,
            onSelected: (_) => setState(() => _options[param.name] = value),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _options.catalog,
    builder: (context, _) =>
        LayoutBuilder(builder: (context, constraints) => _fits(context, constraints.maxWidth) ? _table() : _list()),
  );

  String _label(Param param) => paramLabel(L10n.of(context), param, _options);

  /// Whether the names have room beside the widest of the values.
  bool _fits(BuildContext context, double width) {
    final values = [
      for (final param in _options.shown)
        for (final value in _options.values(param)) valueLabel(L10n.of(context), _options, param, value),
    ];
    return width >=
        widthOf(context, _options.shown.map(_label)) +
            24 +
            widthOf(context, values, Theme.of(context).textTheme.labelLarge) +
            _aroundValue;
  }

  /// Of a chip, beside its text.
  static const _aroundValue = 34.0;

  /// The names above the values.
  Widget _list() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final param in _options.shown) ...[
        Text(_label(param)),
        Padding(key: ValueKey(param.name), padding: const EdgeInsets.only(top: 6, bottom: 12), child: _choices(param)),
      ],
    ],
  );

  Widget _table() => Table(
    columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
    children: [
      for (final param in _options.shown)
        TableRow(
          key: ValueKey(param.name),
          children: [
            Padding(padding: const EdgeInsets.only(right: 24), child: Text(_label(param))),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Align(alignment: Alignment.centerLeft, child: _choices(param)),
            ),
          ],
        ),
    ],
  );
}
