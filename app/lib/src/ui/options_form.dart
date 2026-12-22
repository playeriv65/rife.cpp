import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../state/options.dart';
import 'labels.dart';

/// The parameters of an action: buttons for the values the program names, a field where any number will do.
class OptionsForm extends StatefulWidget {
  final Options options;
  const OptionsForm({super.key, required this.options});

  @override
  State<OptionsForm> createState() => _OptionsFormState();
}

class _OptionsFormState extends State<OptionsForm> {
  Options get _options => widget.options;

  /// Counts the buttons that were pressed; each empties the field.
  int _presses = 0;

  Widget _choices(Param param) {
    final l10n = L10n.of(context);
    final values = _options.values(param);
    final screen = View.of(context).display.refreshRate.round();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (value, label) in [
          if (param.defaultValue == null) (null, valueLabel(l10n, _options, param, null)),
          for (final value in values) (value, valueLabel(l10n, _options, param, value)),
          if (param.name == 'fps' && screen > 0 && !values.contains('$screen')) ('$screen', l10n.screenFps(screen)),
        ])
          ChoiceChip(
            label: Text(label),
            selected: _options[param.name] == value,
            onSelected: (_) => setState(() {
              _options[param.name] = value;
              _presses++;
            }),
          ),
        if (param.isFree) _field(param),
      ],
    );
  }

  Widget _field(Param param) {
    final unit = param.name.endsWith('_mb') ? 'MB' : null;
    return SizedBox(
      width: 96,
      child: TextField(
        key: ValueKey(_presses),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
        decoration: InputDecoration(
          isDense: true,
          border: const OutlineInputBorder(),
          hintText: unit,
          suffixText: unit,
        ),
        onChanged: (text) => setState(() => _options[param.name] = num.tryParse(text)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _options.catalog,
    builder: (context, _) => Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        for (final param in _options.shown)
          TableRow(
            key: ValueKey(param.name),
            children: [
              Padding(padding: const EdgeInsets.only(right: 24), child: Text(paramLabel(L10n.of(context), param))),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Align(alignment: Alignment.centerLeft, child: _choices(param)),
              ),
            ],
          ),
      ],
    ),
  );
}
