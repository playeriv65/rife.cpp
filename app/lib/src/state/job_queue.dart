import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';

sealed class JobState {
  const JobState();
}

class Waiting extends JobState {
  const Waiting();
}

class Running extends JobState {
  final RunProgress? progress;
  const Running([this.progress]);
}

class Done extends JobState {
  final XFile output;
  final Duration duration;
  final double megabytes;
  const Done(this.output, this.duration, this.megabytes);

  Done.fromJson(Json result)
    : this(
        _file(result['output'] as String),
        seconds(result['duration_s'] as num),
        (result['size_mb'] as num).toDouble(),
      );
}

/// A page knows its files by addresses that end in their names.
XFile _file(String output) => switch (Uri.tryParse(output)) {
  Uri(scheme: 'blob', :final fragment) => XFile(output, name: Uri.decodeComponent(fragment)),
  _ => XFile(output),
};

class Failed extends JobState {
  final RifeException error;
  const Failed(this.error);
}

/// One video and what to do with it.
class Job {
  final RifeAction action;
  final XFile input;
  final Map<String, Object> arguments;

  /// Whether an existing output may be replaced.
  final bool replace;
  final _abort = Completer<void>();
  JobState _state = const Waiting();
  List<String> _notKept = const [];

  Job(this.action, this.input, this.arguments, {this.replace = false});

  JobState get state => _state;

  /// What of the video the result will not have, known as soon as it runs ([Rife.run]).
  List<String> get notKept => _notKept;
}

/// Runs jobs one after the other, in the order they were added.
class JobQueue extends ChangeNotifier {
  final Rife _rife;
  final List<Job> _jobs = [];
  Future<void>? _work;

  JobQueue(this._rife);

  List<Job> get jobs => List.unmodifiable(_jobs);

  /// How many run or wait.
  int get unfinished => _jobs.where((job) => job.state is Waiting || job.state is Running).length;

  void add(Job job) {
    _jobs.add(job);
    _start();
  }

  /// Runs a job again that failed because its output exists, and replaces the file.
  void replace(Job job) {
    _jobs[_jobs.indexOf(job)] = Job(job.action, job.input, job.arguments, replace: true);
    _start();
  }

  /// Takes a job off the list; a running one is cancelled.
  void remove(Job job) {
    _jobs.remove(job);
    if (!job._abort.isCompleted) job._abort.complete();
    notifyListeners();
  }

  /// Cancels everything and waits until the unfinished file is deleted.
  Future<void> cancelAll() async {
    jobs.forEach(remove);
    await _work;
  }

  void _start() {
    notifyListeners();
    _work ??= _runAll().whenComplete(() => _work = null);
  }

  Iterable<Job> get _waiting => _jobs.where((job) => job.state is Waiting);

  Future<void> _runAll() async {
    while (_waiting.isNotEmpty) {
      await _run(_waiting.first);
    }
  }

  Future<void> _run(Job job) async {
    _setState(job, const Running());
    try {
      final result = await _rife.run(
        job.action.id,
        {'input': job.input.path, ...job.arguments},
        replace: job.replace,
        onProgress: (progress) => _setState(job, Running(progress)),
        onNotKept: (notKept) {
          job._notKept = notKept;
          notifyListeners();
        },
        abort: job._abort.future,
      );
      _setState(job, Done.fromJson(result));
    } on RifeException catch (e) {
      _setState(job, Failed(e));
    }
  }

  void _setState(Job job, JobState state) {
    job._state = state;
    notifyListeners();
  }
}
