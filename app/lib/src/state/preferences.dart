import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../ports/store.dart';

/// Values that outlive the program, read once at its start.
class Preferences extends ChangeNotifier {
  final Store _store;
  final Json _values;
  Future<void> _writing = Future.value();
  final _outside = StreamController<void>.broadcast(sync: true);
  Preferences._(this._store, this._values, Stream<Json>? changes) {
    changes?.listen((values) {
      _values
        ..clear()
        ..addAll(values);
      _outside.add(null);
      notifyListeners();
    });
  }

  /// [changes]: what others write into the same [store].
  static Future<Preferences> load(Store store, {Stream<Json>? changes}) async =>
      Preferences._(store, await store.read(), changes);

  /// When others have changed something.
  Stream<void> get outside => _outside.stream;

  Object? operator [](String name) => _values[name];

  /// The language of the texts, a code like `en`; null: that of the system.
  String? get chosenLanguage => _values['language'] as String?;
  set chosenLanguage(String? code) => this['language'] = code;
  String get language => chosenLanguage ?? PlatformDispatcher.instance.locale.languageCode;

  void operator []=(String name, Object? value) {
    _values[name] = value;
    _writing = _writing.then((_) => _store.write(_values));
    notifyListeners();
  }
}
