import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../state/devices.dart';
import '../state/speed_test.dart';
import 'device_report.dart';
import 'labels.dart';
import 'report.dart';

/// What this computer has for new frames, and how fast it makes them. Everything comes through the port `Rife`, so that the page
/// also works in a browser (test/architecture).
class DevicePage extends StatelessWidget {
  final Devices devices;
  const DevicePage({super.key, required this.devices});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: devices,
    builder: (context, _) => switch (devices) {
      Devices(:final chosen?) => ListenableBuilder(
        listenable: devices.testOf(chosen),
        builder: (context, _) => _Facts(devices: devices, device: chosen, test: devices.testOf(chosen)),
      ),
      Devices(:final failure?) => ErrorView(errorText(L10n.of(context), failure), failure.code),
      _ => const SizedBox.shrink(),
    },
  );
}

class _Facts extends StatelessWidget {
  final Devices devices;
  final Device device;
  final SpeedTest test;
  const _Facts({required this.devices, required this.device, required this.test});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 880;
        final speeds = [
          for (final lines in SpeedTest.sizes.keys)
            if (test.speedsAt(lines) case final speeds?) _Speeds(test: test, lines: lines, speeds: speeds),
        ];
        final left = [if (test.rates case final rates?) _rates(l10n, rates), _about(l10n)];
        final right = [_engine(l10n, textTheme, colorScheme)];
        return ListView(
          padding: const EdgeInsets.all(28),
          children: [
            if (devices.all.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final each in devices.all)
                      ChoiceChip(
                        label: Text(each.name),
                        selected: each == device,
                        onSelected: (_) => devices.chosen = each,
                      ),
                  ],
                ),
              ),
            Text(device.name, style: textTheme.headlineSmall),
            const SizedBox(height: 4),
            _headline(l10n, textTheme, colorScheme),
            const SizedBox(height: 16),
            _buttons(context, l10n),
            if (test.busy) ...[const SizedBox(height: 12), Text(l10n.busyWhenMeasured, style: textTheme.bodySmall)],
            if (speeds.isNotEmpty) ...[const SizedBox(height: 28), _Columns(wide: wide, children: speeds)],
            const SizedBox(height: 28),
            _Columns(
              wide: wide,
              children: [
                for (final column in [left, right])
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 28, children: column),
              ],
            ),
          ],
        );
      },
    );
  }

  /// In a line: whether it does, and how well.
  Widget _headline(L10n l10n, TextTheme texts, ColorScheme colors) {
    if (device.missing case final missing?) {
      return SelectableText(l10n.cannotRun(missing), style: TextStyle(color: colors.error));
    }
    if (test.wrong case final wrong?) return Text(errorText(l10n, wrong), style: TextStyle(color: colors.error));
    final [hd, uhd] = [for (final lines in SpeedTest.sizes.keys) test.recommendedAt(lines)];
    return Text(
      hd == null || uhd == null
          ? l10n.runsHere
          : l10n.recommendedLevels(qualityLabel(l10n, hd), qualityLabel(l10n, uhd)),
      style: texts.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
    );
  }

  Widget _buttons(BuildContext context, L10n l10n) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (test.progress case final progress?) ...[
        SizedBox(
          width: 160,
          child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(2)),
        ),
        Text(l10n.measuring),
        TextButton(onPressed: test.end, child: Text(l10n.cancel)),
      ] else if (device.missing == null)
        FilledButton.tonalIcon(
          onPressed: test.again,
          icon: const Icon(Icons.speed),
          label: Text(test.speedsAt(SpeedTest.sizes.keys.first) == null ? l10n.measure : l10n.measureAgain),
        ),
      OutlinedButton.icon(
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: deviceReport(device, test)));
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(l10n.copied), behavior: SnackBarBehavior.floating, width: 280));
          }
        },
        icon: const Icon(Icons.copy),
        label: Text(l10n.copyForIssue),
      ),
      ReportButton(test.wrong?.code ?? 'device'),
    ],
  );

  Widget _rates(L10n l10n, Rates rates) {
    String rate(double value, String unit) => '${rateNumber(value)} $unit';
    return _Section(
      title: l10n.basicRates,
      note: switch (rates.megahertz) {
        final mhz? => '${mhz.round()} MHz',
        null => null,
      },
      rows: [
        for (final (name, value, unit) in [
          (l10n.memoryRead, rates.readGbS, 'GB/s'),
          (l10n.memoryWrite, rates.writeGbS, 'GB/s'),
          (l10n.memoryCopy, rates.copyGbS, 'GB/s'),
          (l10n.arithmetic('fp16'), rates.fp16Tflops, 'TFLOPS'),
          (l10n.arithmetic('fp32'), rates.fp32Tflops, 'TFLOPS'),
          (l10n.matrixArithmetic('fp16'), rates.matrixTflops, 'TFLOPS'),
          (l10n.matrixArithmetic('int8'), rates.matrixInt8Tops, 'TOPS'),
          (l10n.imageSamples, rates.gsamplesS, 'G/s'),
        ])
          if (value != null) _Row(name, value: rate(value, unit)),
      ],
    );
  }

  Widget _about(L10n l10n) => _Section(
    title: l10n.gpu,
    rows: [
      if (device.kind case final kind?) _Row(l10n.kind, value: kindLabel(l10n, kind)),
      if (device.memoryGb case final memory?)
        _Row(
          l10n.memory,
          value: '${shortNumber(memory, digits: 1)} GB${device.kind == 'integrated' ? l10n.shared : ''}',
        ),
      if (device.driver case final driver?) _Row(l10n.driver, value: driver),
      if (device.vulkan case final vulkan?) _Row('Vulkan', value: vulkan),
      if (device.browser case final browser?) _Row(l10n.browser, value: browser),
    ],
  );

  Widget _engine(L10n l10n, TextTheme texts, ColorScheme colors) => _Section(
    title: l10n.whatIsUsed,
    lead: device.missing == null ? pathText(l10n, device) : null,
    rows: [
      for (final feature in device.features)
        _Row(
          featureLabel(l10n, feature),
          detail: feature.technical,
          value: [if (feature.value.isNotEmpty) feature.value, useLabel(l10n, feature)].join('  ·  '),
          color: switch (feature) {
            (present: false, use: Use.needed, id: _, name: _, technical: _, value: _) => colors.error,
            (present: true, use: Use.needed || Use.used, id: _, name: _, technical: _, value: _) => colors.primary,
            _ => colors.onSurfaceVariant,
          },
        ),
    ],
  );
}

/// Side by side where there is room.
class _Columns extends StatelessWidget {
  final bool wide;
  final List<Widget> children;
  const _Columns({required this.wide, required this.children});

  @override
  Widget build(BuildContext context) => wide
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 40,
          children: [
            for (final child in children) Expanded(child: child),
            if (children.length == 1) const Spacer(),
          ],
        )
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 28, children: children);
}

class _Section extends StatelessWidget {
  final String title;
  final String? note;
  final String? lead;
  final List<Widget> rows;
  const _Section({required this.title, this.note, this.lead, required this.rows});

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: textTheme.titleMedium)),
            if (note case final note?) Text(note, style: textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 8),
        if (lead case final lead?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(lead, style: TextStyle(color: colorScheme.onSurfaceVariant)),
          ),
        ...rows,
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String? detail;
  final String value;
  final Color? color;
  const _Row(this.label, {this.detail, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colorScheme.outlineVariant, width: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label),
                if (detail case final detail?)
                  Text(detail, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}

/// The times of a size of video, a line for every level.
class _Speeds extends StatelessWidget {
  final SpeedTest test;
  final int lines;
  final Speeds speeds;
  const _Speeds({required this.test, required this.lines, required this.speeds});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final head = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final recommended = test.recommendedAt(lines);
    Widget cell(Widget child, {bool first = false}) => Padding(
      padding: EdgeInsets.fromLTRB(first ? 8 : 0, 7, 8, 7),
      child: Align(alignment: first ? Alignment.centerLeft : Alignment.centerRight, child: child),
    );
    Widget number(String text) =>
        cell(Text(text, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])));
    Widget keepsUp(Speed speed, int fps) => cell(
      SpeedTest.keepsUp(speed, fps: fps)
          ? Icon(Icons.check, size: 18, color: colorScheme.primary, semanticLabel: l10n.yes)
          : Icon(Icons.close, size: 18, color: colorScheme.outline, semanticLabel: l10n.no),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(lines == 1080 ? '1080p' : '4K', style: textTheme.titleMedium),
        Table(
          columnWidths: const {
            0: FlexColumnWidth(2.2),
            1: FlexColumnWidth(),
            2: FlexColumnWidth(),
            3: FlexColumnWidth(1.1),
            4: FlexColumnWidth(),
            5: FlexColumnWidth(),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(
            horizontalInside: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
            top: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
          ),
          children: [
            TableRow(
              children: [
                cell(Text(l10n.quality, style: head), first: true),
                for (final text in [l10n.meanMs, 'P95', l10n.newFramesPerSecond, '60 fps', '120 fps'])
                  cell(Text(text, style: head, textAlign: TextAlign.end)),
              ],
            ),
            for (final MapEntry(key: quality, value: speed) in speeds.entries)
              TableRow(
                decoration: quality == recommended ? BoxDecoration(color: colorScheme.secondaryContainer) : null,
                children: [
                  cell(
                    first: true,
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(qualityLabel(l10n, quality)),
                        if (quality == recommended)
                          Text(l10n.recommended, style: textTheme.labelSmall?.copyWith(color: colorScheme.primary)),
                      ],
                    ),
                  ),
                  number(speed.gpuMs.toStringAsFixed(1)),
                  number(speed.gpuP95Ms.toStringAsFixed(1)),
                  number('${speed.newFps.round()}'),
                  keepsUp(speed, 60),
                  keepsUp(speed, 120),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
