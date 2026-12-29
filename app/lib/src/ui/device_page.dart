import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/device.dart';
import '../state/devices.dart';
import '../state/playback.dart';
import '../state/speed_test.dart';
import '../state/tuning.dart';
import 'device_report.dart';
import 'device_texts.dart';
import 'labels.dart';
import 'level_table.dart';
import 'pages_level.dart';
import 'preparation.dart';
import 'report.dart';
import 'room.dart';

/// What this computer has for new frames, and how fast it makes them; in the extension also what the videos of other pages get. Everything comes through the
/// port `Rife`, so that the page also works in a browser (test/architecture).
class DevicePage extends StatelessWidget {
  final Devices devices;

  /// null in a browser.
  final Tuning? tuning;
  final Playback playback;

  /// Whether the preset is chosen here, for the videos of other pages.
  final bool choosesForPages;

  /// To the page where the GPU can be tuned.
  final VoidCallback onSettings;
  const DevicePage({
    super.key,
    required this.devices,
    required this.tuning,
    required this.playback,
    required this.choosesForPages,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: devices,
    builder: (context, _) {
      final device = devices.chosen;
      final test = device == null ? devices.speedTest : devices.testOf(device);
      return ListenableBuilder(
        listenable: Listenable.merge([test, tuning, if (choosesForPages) playback]),
        builder: (context, _) => _Facts(this, device: device, test: test),
      );
    },
  );
}

class _Facts extends StatelessWidget {
  final DevicePage page;

  /// null: it is not known yet, or there is none.
  final Device? device;
  final SpeedTest test;
  const _Facts(this.page, {required this.device, required this.test});

  Devices get devices => page.devices;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final table = device?.missing != null || test.levelNames.isEmpty
            ? null
            : LevelTable(test, fps: page.playback.fps);
        final about = [if (device case final device?) _about(l10n, device)];
        final engine = [if (device case final device?) _engine(l10n, device, textTheme, colorScheme)];
        // Below the others, because they are not known from the start
        final rates = [if (test.rates case final rates?) _rates(l10n, rates)];
        // Room for text comes before room around it
        final side = constraints.maxWidth < 720 ? 16.0 : 28.0;
        final width = constraints.maxWidth - 2 * side;
        // A line of facts: a name and its value
        final facts =
            widthOf(context, ['VK_KHR_cooperative_matrix, fp16'], textTheme.bodySmall) +
            16 +
            widthOf(context, ['16x16x16  ·  ${l10n.useYes}']);
        final rest = table == null ? 0.0 : width - LevelTable.roomFor(context, test) - _Columns.gap;
        return ListView(
          padding: EdgeInsets.all(side) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          children: [
            if (devices.all.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: lineGap(context, 8),
                  children: [
                    for (final each in devices.all)
                      ChoiceChip(
                        label: chipText(each.name),
                        selected: each == device,
                        onSelected: (_) => devices.chosen = each,
                      ),
                  ],
                ),
              ),
            Text(device?.name ?? (devices.failure == null ? '' : l10n.thisDevice), style: textTheme.headlineSmall),
            const SizedBox(height: 4),
            _figures(context, l10n, textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            _buttons(context, l10n),
            if (page.choosesForPages) ...[const SizedBox(height: 16), PagesLevel(page.playback)],
            SizedBox(height: lineGap(context, 12)),
            PreparationNote(
              devices: devices,
              device: device,
              test: test,
              fps: page.playback.fps,
              // On a phone the reminder has a line of its own above it, which comes and goes too
              keepsRoom: width >= 600 || _reminded == null,
            ),
            const SizedBox(height: 8),
            if (table != null && rest >= facts)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: _Columns.gap,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 28,
                      children: [
                        table,
                        _Columns([about, rates]),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: math.min(rest, 440),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: engine),
                  ),
                ],
              )
            else ...[
              if (table != null) ...[table, const SizedBox(height: 28)],
              if (width >= 2 * facts + _Columns.gap)
                _Columns([
                  [...about, ...rates],
                  engine,
                ])
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 28,
                  children: [...about, ...engine, ...rates],
                ),
            ],
          ],
        );
      },
    );
  }

  /// In a line: what memory and arithmetic reached, and when that was.
  Widget _figures(BuildContext context, L10n l10n, TextStyle? style) {
    final now = test.now;
    final figures = [
      if (now?.readGbS case final memory?) l10n.memoryNow(rateNumber(memory)),
      if (now?.fp16Tflops case final arithmetic?) '${rateNumber(arithmetic)} TFLOPS',
      if (test.at case final at?) l10n.measuredAt(_when(context, at)),
    ].join(' · ');
    final runs = device != null && device!.missing == null && test.failure == null && test.wrong == null;
    // A space keeps the height of the line
    return Text(figures.isNotEmpty ? figures : (runs ? l10n.runsHere : ' '), style: style);
  }

  /// `14:05`, and before it the day unless that is today.
  static String _when(BuildContext context, DateTime at) {
    final texts = MaterialLocalizations.of(context);
    final time = texts.formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true);
    return DateUtils.isSameDay(at, DateTime.now()) ? time : '${texts.formatShortMonthDay(at)} $time';
  }

  /// null: nothing reminds of the tuning now.
  Tuning? get _reminded => switch (page.tuning) {
    final tuning?
        when tuning.reminds &&
            device == devices.used &&
            test.progress == null &&
            test.failure == null &&
            test.sizes.isNotEmpty =>
      tuning,
    _ => null,
  };

  Widget _buttons(BuildContext context, L10n l10n) => Wrap(
    spacing: 12,
    runSpacing: lineGap(context, 12),
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (test.progress case final progress?) ...[
        SizedBox(
          width: 160,
          child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(2)),
        ),
        Text(l10n.measuring),
        TextButton(onPressed: test.end, child: Text(l10n.cancel)),
      ] else if (device?.missing == null)
        FilledButton.tonalIcon(
          onPressed: device == null ? null : test.again,
          icon: const Icon(Icons.speed),
          label: Text(test.sizes.isEmpty ? l10n.measure : l10n.measureAgain),
        ),
      const ReportButton('device', builder: ReportButton.filled),
      OutlinedButton.icon(
        onPressed: device == null
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: deviceReport(device!, test)));
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(l10n.copied), behavior: SnackBarBehavior.floating, width: 280));
                }
              },
        icon: const Icon(Icons.copy),
        label: Text(l10n.copyForIssue),
      ),
      if (test.busy) Text(l10n.busyWhenMeasured, style: Theme.of(context).textTheme.bodySmall),
      if (_reminded case final tuning?)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(l10n.tuningHint, style: Theme.of(context).textTheme.bodySmall)),
            TextButton(onPressed: page.onSettings, child: Text(l10n.settings)),
            IconButton(
              tooltip: l10n.close,
              iconSize: 18,
              visualDensity: Theme.of(context).visualDensity,
              icon: const Icon(Icons.close),
              onPressed: tuning.dismiss,
            ),
          ],
        ),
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

  Widget _about(L10n l10n, Device device) => _Section(
    title: DeviceTexts(l10n, processor: device.isProcessor).label,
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

  Widget _engine(L10n l10n, Device device, TextTheme texts, ColorScheme colors) => _Section(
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

/// Columns side by side, as wide as the page together.
class _Columns extends StatelessWidget {
  static const gap = 32.0;

  final List<List<Widget>> children;
  const _Columns(this.children);

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: gap,
    children: [
      for (final column in children)
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 28, children: column),
        ),
    ],
  );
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
      padding: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colorScheme.outlineVariant, width: 0.5)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Large letters leave no room for the value beside the name
          final below = constraints.maxWidth < 240 * lettersOf(context);
          final names = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              if (detail case final detail?)
                Text(detail, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
            ],
          );
          final number = Text(
            value,
            textAlign: below ? TextAlign.start : TextAlign.end,
            style: TextStyle(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
          );
          return below
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [names, number])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    Expanded(flex: 3, child: names),
                    Expanded(flex: 2, child: number),
                  ],
                );
        },
      ),
    );
  }
}
