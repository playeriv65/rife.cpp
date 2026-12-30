import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/rife.dart';

import 'contract.dart' as contract;

/// A writing action that runs until the test ends it.
class PendingRun {
  final String action;
  final Map<String, Object> arguments;
  final bool replace;
  final void Function(RunProgress)? onProgress;
  final void Function(List<String>)? onNotKept;
  final void Function(Json)? onFields;
  final _result = Completer<Json>();
  bool aborted = false;

  PendingRun(this.action, this.arguments, this.replace, this.onProgress, this.onNotKept, this.onFields);

  void finish(String output) => _result.complete({'ok': true, 'output': output, 'duration_s': 6, 'size_mb': 12.5});
  void done() => _result.complete({'ok': true});

  /// The speed test ends. [slowdown]: of the GPU since the times of the contract.
  /// [leftOut]: levels like `2160 1080/4` that it did not have to time.
  /// [p99]: ms of such levels in place of those of the contract.
  void finishTest({
    double cpuMs = 0.8,
    bool settled = true,
    double slowdown = 1,
    Set<String> leftOut = const {},
    Map<String, double> p99 = const {},
    bool onProcessor = false,
  }) => _result.complete(
    MemoryRife._json({
      'ok': true,
      ...contract.presets(
        cpuMs: cpuMs,
        settled: settled,
        slowdown: slowdown,
        brief: arguments['extent'] == 'brief',
        leftOut: leftOut,
        p99: p99,
        onProcessor: onProcessor,
      ),
    }),
  );

  /// It says how many kernels of each level, or of the `test_picture`, are compiled.
  void compiles(Map<String, List<int>> kernels) => onFields!(MemoryRife._json({'progress': 0, 'kernels': kernels}));

  /// It has found so many of the presets of 1080p, the fastest first.
  void finds(int presets, {double slowdown = 1}) => tells([contract.known(presets, slowdown: slowdown)]);

  /// It has found these [sizes] and times a level.
  void tells(List<Map<String, Object>> sizes, {int? lines, String? level}) => onFields!(
    MemoryRife._json({
      'progress': 0.5,
      'kernels': contract.compiled,
      if (level != null) 'timing': {'lines': lines, 'level': level},
      'sizes': sizes,
    }),
  );

  /// The whole test up to the moment when it times the level number [step] of all, and what it has found by then.
  void times(int step, {double slowdown = 1}) {
    final all = (contract.presets(slowdown: slowdown)['sizes']! as List).cast<Map<String, Object>>();
    final done = <Map<String, Object>>[];
    for (final size in all) {
      final items = (size['items']! as List).cast<Map<String, Object>>();
      if (step < items.length) {
        return tells(
          [
            ...done,
            if (step > 0)
              {
                ...size,
                'items': items.take(step).toList(),
                'presets': contract.without(size, const {'balanced', 'quality'}),
              },
          ],
          lines: size['lines']! as int,
          level: items[step]['level']! as String,
        );
      }
      step -= items.length;
      done.add(size);
    }
    tells(done);
  }

  void fail(String code) => _result.completeError(RifeException(code, 'message of $code'));
}

/// `rife` without a process: lists and probes answer at once, writing actions wait in [runs] for the test.
class MemoryRife implements Rife {
  final List<PendingRun> runs = [];

  /// The speed tests, which wait as well.
  final List<PendingRun> speedTests = [];

  /// The requests for pictures, and how to answer them.
  final List<({String input, Duration start, double fps, int width, int height})> frameRequests = [];
  Stream<Uint8List> Function(int width, int height) pictures = (_, _) => const Stream.empty();

  /// Actions that fail, and why.
  final Set<String> failing = {};
  String failure = 'no_device';

  /// What `model.list` answers, how often it asked GitHub, and whether that could not be reached.
  List<Json> models = [...contract.lists['model.list']!];
  List<Json> offered = [...contract.offered];
  int asked = 0;
  bool offline = false;

  /// What `device.list` answers.
  List<Json> devices = [...contract.lists['device.list']!];

  /// How often `device.rates` has measured.
  int rated = 0;

  /// What `device.describe` says of the tuning of the first GPU.
  Json? tuned;

  /// Answers the actions about players.
  FutureOr<Object> Function(String action, Map<String, Object> arguments, {required bool dryRun}) players = (
    _,
    _, {
    required dryRun,
  }) => {'items': const <Object>[]};

  Json probe = {'width': 320, 'height': 180, 'fps': 24.0, 'duration_s': 3.0};

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) async {
    if (action == 'actions') return _json({'version': '0.1.0', 'actions': contract.actions});
    if (failing.contains(action)) throw RifeException(failure, action);
    if (action == 'model.list') {
      if (arguments['which'] == 'all') asked++;
      return _json({
        'items': [...models, if (arguments['which'] == 'all') ...offered],
        if (offline) 'not_refreshed': 'x',
      });
    }
    if (action == 'device.list') return _json({'items': devices});
    if (contract.lists[action] case final items?) return _json({'items': items});
    if (action == 'device.describe') {
      final id = arguments['device']! as String;
      return _json({...contract.describe(id), if (id == '0') 'tuned': ?tuned});
    }
    if (action == 'device.untune') {
      tuned = null;
      return _json({'ok': true});
    }
    if (action == 'device.rates') {
      rated++;
      return _json({'ok': true, ...contract.rates});
    }
    if (action == 'video.probe') return probe;
    if (action.startsWith('player.')) return _json(await players(action, arguments, dryRun: dryRun));
    if (arguments['known'] case final String known) {
      return _json({
        'sizes': [for (final size in (jsonDecode(known) as List).cast<Json>()) contract.presetsBy(size)],
      });
    }
    final run = PendingRun(action, arguments, replace, onProgress, onNotKept, onFields);
    (action == 'device.presets' ? speedTests : runs).add(run);
    abort?.then((_) {
      run.aborted = true;
      if (!run._result.isCompleted) run.fail('cancelled');
    });
    return run._result.future;
  }

  static Json _json(Object value) => jsonDecode(jsonEncode(value)) as Json;

  @override
  Stream<Uint8List> frames(
    String input, {
    required Duration start,
    required double fps,
    required int width,
    required int height,
  }) {
    frameRequests.add((input: input, start: start, fps: fps, width: width, height: height));
    return pictures(width, height);
  }
}
