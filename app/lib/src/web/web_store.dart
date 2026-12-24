import 'dart:convert';

import 'package:web/web.dart';

import '../model/action.dart';
import '../ports/store.dart';

/// JSON under a name in the storage of the site.
class WebStore implements Store {
  final String _name;
  const WebStore(this._name);

  @override
  Future<Json> read() async {
    try {
      return jsonDecode(window.localStorage.getItem(_name) ?? '{}') as Json;
    } on FormatException {
      return {};
    }
  }

  @override
  Future<void> write(Json values) async => window.localStorage.setItem(_name, jsonEncode(values));
}
