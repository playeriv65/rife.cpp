import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/player_status.dart';
import '../ports/files.dart';
import '../state/demo_comparison.dart';
import '../state/devices.dart';
import '../state/job_queue.dart';
import '../state/models.dart';
import '../state/playback.dart';
import '../state/reporter.dart';
import '../state/speed_reports.dart';
import '../state/speed_test.dart';
import '../state/tuning.dart';
import 'labels.dart';
import 'report_sheet.dart';
import 'speed_switch.dart';

/// Gives the pages below it the way to send a report. A program that was built without an address for them has none, and its [ReportButton]s are empty.
class Reporting extends InheritedWidget {
  final Reporter? reporter;
  final SpeedReports? speeds;
  final Files files;
  const Reporting({super.key, required this.reporter, required this.speeds, required this.files, required super.child});

  static Reporting? of(BuildContext context) => switch (context.getInheritedWidgetOfExactType<Reporting>()) {
    final reporting? when reporting.reporter != null => reporting,
    _ => null,
  };

  /// It is the same from the start of the program to its end.
  @override
  bool updateShouldNotify(Reporting old) => false;
}

/// What the person can mend alone, or knows already.
const _ordinary = {
  ...{'output_exists', 'rate_reached', 'input_missing', 'output_unwritable', 'disk_full', 'no_connection', 'cancelled'},
  ...{
    'curl_missing',
    'ffmpeg_missing',
    'not_readable',
    'program_too_old',
    'device_busy',
    'codec_unknown',
    'sound_unknown',
  },
  ...{'unknown_format', 'not_a_video', 'untrusted', 'no_model'},
};

/// "Send report". [about]: the code of the error beside it, or a page; nothing is shown for errors that no report helps with.
class ReportButton extends StatelessWidget {
  final String about;

  /// Another look, for the panels over the film.
  final Widget Function(VoidCallback open, String label)? builder;
  const ReportButton(this.about, {super.key, this.builder});

  /// The look on a page where people search for it.
  static Widget filled(VoidCallback open, String label) =>
      FilledButton.tonalIcon(onPressed: open, icon: const Icon(Icons.outgoing_mail), label: Text(label));

  @override
  Widget build(BuildContext context) {
    final reporting = Reporting.of(context);
    if (reporting == null || _ordinary.contains(about)) return const SizedBox.shrink();
    final label = L10n.of(context).sendReport;
    void open() => ReportDialogs.of(context)?.open(about);
    return builder?.call(open, label) ??
        TextButton.icon(onPressed: open, icon: const Icon(Icons.outgoing_mail), label: Text(label));
  }
}

/// An error in the middle of a page.
class ErrorView extends StatelessWidget {
  final String text;
  final String code;
  const ErrorView(this.text, this.code, {super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(text, textAlign: TextAlign.center),
          ReportButton(code),
        ],
      ),
    ),
  );
}

/// Where a report is asked for from outside of the interface, as the log over a web page does, and what to call when its sheet is closed.
typedef AskedReport = ({String about, void Function() closed});

/// Opens every dialog about reports, one at a time: the sheet, and by itself a question after a start that did not come to its end, after a failure that a
/// report helps with, and after a speed test. A film that plays is not covered: the questions wait until it is paused or closed.
class ReportDialogs extends StatefulWidget {
  final Stream<AskedReport>? asked;
  final Devices devices;
  final Tuning? tuning;
  final Playback playback;
  final DemoComparison? comparison;
  final JobQueue queue;
  final Models models;
  final Widget child;
  const ReportDialogs({
    super.key,
    required this.asked,
    required this.devices,
    required this.tuning,
    required this.playback,
    required this.comparison,
    required this.queue,
    required this.models,
    required this.child,
  });

  static ReportDialogsState? of(BuildContext context) => context.findAncestorStateOfType();

  @override
  State<ReportDialogs> createState() => ReportDialogsState();
}

class ReportDialogsState extends State<ReportDialogs> {
  late final Reporting? _reporting = Reporting.of(context);
  late final Listenable _sources = Listenable.merge([
    widget.devices,
    widget.devices.speedTest,
    widget.tuning,
    widget.playback,
    widget.comparison,
    widget.queue,
    widget.models,
    _reporting?.speeds?.unanswered,
  ]);
  StreamSubscription<AskedReport>? _outside;

  // What waits for its dialog
  final _asked = <AskedReport>[];
  late bool _crashed = _reporting?.reporter!.log.crashed ?? false;
  final _failures = <({String code, String text})>[];

  /// The codes of the failures that were offered since the start of the program.
  final _offered = <String>{};
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _sources.addListener(_look);
    _outside = widget.asked?.listen((asked) {
      _asked.add(asked);
      _next();
    });
  }

  /// Also when a dialog or menu above this page is closed.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.isCurrentOf(context);
    _look();
  }

  @override
  void dispose() {
    _sources.removeListener(_look);
    _outside?.cancel();
    super.dispose();
  }

  void _look() {
    final l10n = L10n.of(context);
    final ReportDialogs(:devices, :tuning, :playback, :comparison, :queue, :models) = widget;
    for (final device in {devices.used, devices.chosen}) {
      final test = device == null ? devices.speedTest : devices.testOf(device);
      if (troubleOf(l10n, devices, device, test) case (:final code, :final text)?) failed(code, text);
    }
    if (playback.error case final error?) {
      failed(error.code, playerErrorText(l10n, error, playback));
    } else if (playback.motion == Motion.failed) {
      failed(playback.failedCode, motionText(l10n, playback));
    }
    for (final error in [
      comparison?.error,
      tuning?.failure,
      for (final job in queue.jobs)
        if (job.state case Failed(:final error)) error,
      for (final model in models.all) models.error(model),
    ].nonNulls) {
      failed(error.code, errorText(l10n, error, processor: devices.speedTest.processor));
    }
    _next();
  }

  /// Offers a report about a failure, once for each [code].
  void failed(String code, String text) {
    if (_ordinary.contains(code) || !_offered.add(code)) return;
    _failures.add((code: code, text: text));
    _next();
  }

  /// Opens the sheet because a person asks for it. [about]: see [Reporter.collect].
  void open(String about) {
    if (_open) return;
    _offered.add(about);
    _failures.removeWhere((failure) => failure.code == about);
    _show(() => _sheet(about));
  }

  Future<void> _show(Future<void> Function() dialog) async {
    _open = true;
    await dialog();
    _open = false;
    _next();
  }

  /// A film plays or is about to, or the window is too small for a dialog.
  bool get _busy {
    final playback = widget.playback;
    return playback.small || playback.motion == Motion.opening || (playback.alone && playback.status.playing);
  }

  /// Opens the next one that waits, not while the page is being built.
  void _next() => scheduleMicrotask(() {
    if (_open || !mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (_asked.isNotEmpty) {
      final (:about, :closed) = _asked.removeAt(0);
      _show(() async {
        await _sheet(about);
        closed();
      });
    } else if (_reporting == null || _busy) {
      return;
    } else if (_crashed) {
      _crashed = false;
      final l10n = L10n.of(context);
      _show(() => _offer(l10n.crashed, 'crash', no: l10n.dontSend));
    } else if (_failures.isNotEmpty) {
      final (:code, :text) = _failures.removeAt(0);
      _show(() => _offer(text, code, no: L10n.of(context).close));
    } else if (_reporting.speeds!.unanswered.value case final test?) {
      _reporting.speeds!.unanswered.value = null;
      _show(() => _askForSpeeds(_reporting.speeds!, test));
    }
  });

  Future<void> _sheet(String about) async {
    final Reporting(:reporter!, :files) = _reporting!;
    await reporter.ready();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ReportSheet(reporter: reporter, files: files, report: reporter.collect(about)),
    );
  }

  Future<void> _offer(String text, String about, {required String no}) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => _Question(text, yes: L10n.of(context).sendReport, no: no),
    );
    if (yes ?? false) await _sheet(about);
  }

  Future<void> _askForSpeeds(SpeedReports speeds, SpeedTest test) async {
    var always = true;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) {
        final l10n = L10n.of(context);
        return _Question(
          l10n.speedQuestion,
          yes: l10n.send,
          no: l10n.dontSend,
          noIsKept: true,
          children: [
            StatefulBuilder(
              builder: (context, setState) => CheckboxListTile(
                title: Text(l10n.sendAlways, style: Theme.of(context).textTheme.bodyMedium),
                horizontalTitleGap: 4,
                value: always,
                onChanged: (on) => setState(() => always = on!),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            SpeedContentButton(speeds, test),
          ],
        );
      },
    );
    switch (answer) {
      case true:
        unawaited(speeds.send(test, always: always));
      case false:
        speeds.refuse();
      case null: // the next test asks again
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Asks whether something may be sent. The answer is that of [showDialog]; null: closed without one. No button has the focus, because nobody expects the dialog:
/// a key that was meant for the page must not send anything.
class _Question extends StatelessWidget {
  final String text, yes, no;

  /// Whether [no] is more than closing the dialog, which then has a button of its own.
  final bool noIsKept;
  final List<Widget> children;
  const _Question(this.text, {required this.yes, required this.no, this.noIsKept = false, this.children = const []});

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(16),
    constraints: const BoxConstraints(minWidth: 280, maxWidth: 440),
    scrollable: true,
    titlePadding: EdgeInsets.fromLTRB(24, 20, noIsKept ? 12 : 24, 0),
    title: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(padding: const EdgeInsets.only(top: 6), child: Text(text)),
        ),
        if (noIsKept)
          IconButton(
            tooltip: L10n.of(context).close,
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
      ],
    ),
    titleTextStyle: Theme.of(context).textTheme.titleMedium,
    contentPadding: const EdgeInsets.fromLTRB(12, 8, 24, 0), // boxes and buttons have room around what is seen of them
    content: children.isEmpty
        ? null
        : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children),
    actionsPadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(no)),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
    ],
  );
}
