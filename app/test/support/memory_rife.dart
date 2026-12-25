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
  final _result = Completer<Json>();
  bool aborted = false;

  PendingRun(this.action, this.arguments, this.replace, this.onProgress, this.onNotKept);

  void finish(String output) => _result.complete({'ok': true, 'output': output, 'duration_s': 6, 'size_mb': 12.5});
  void done() => _result.complete({'ok': true});
  void finishTest({double cpuMs = 0.8}) =>
      _result.complete({'ok': true, 'items': contract.speeds(arguments['height']! as int, cpuMs: cpuMs)});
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

  /// What `device.describe` says of the tuning of the first GPU.
  Json? tuned;

  Json probe = {'width': 320, 'height': 180, 'fps': 24.0, 'duration_s': 3.0};

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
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
    if (contract.lists[action] case final items?) return _json({'items': items});
    if (action == 'device.describe') {
      final id = arguments['device']! as String;
      return _json({...contract.describe(id), if (id == '0') 'tuned': ?tuned});
    }
    if (action == 'device.untune') {
      tuned = null;
      return _json({'ok': true});
    }
    if (action == 'device.rates') return _json({'ok': true, ...contract.rates});
    if (action == 'video.probe') return probe;
    final run = PendingRun(action, arguments, replace, onProgress, onNotKept);
    (action == 'device.benchmark' ? speedTests : runs).add(run);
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
