import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../ports/store.dart';

/// Values that outlive the program, read once at its start.
class Preferences extends ChangeNotifier {
  final Store _store;
  final Json _values;
  Future<void> _writing = Future.value();
  Preferences._(this._store, this._values);

  static Future<Preferences> load(Store store) async => Preferences._(store, await store.read());

  Object? operator [](String name) => _values[name];

  /// The language of the texts, a code like `en`: that of the system until another one is chosen.
  String get language => _values['language'] as String? ?? PlatformDispatcher.instance.locale.languageCode;

  void operator []=(String name, Object? value) {
    _values[name] = value;
    _writing = _writing.then((_) => _store.write(_values));
    notifyListeners();
  }
}
