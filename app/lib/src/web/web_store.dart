import 'dart:convert';
import 'dart:js_interop';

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

/// The same in the storage of the browser extension, where the part of it that lies in other pages reads it too (web/extension/content.js).
class ExtensionStore implements Store {
  final String _name;
  const ExtensionStore(this._name);

  @override
  Future<Json> read() async {
    final all = (await _storage.get(_name).toDart).dartify()! as Map;
    return jsonDecode(all[_name] as String? ?? '{}') as Json;
  }

  @override
  Future<void> write(Json values) => _storage.set({_name: jsonEncode(values)}.jsify()! as JSObject).toDart;
}

@JS('chrome.storage.local')
external _StorageArea get _storage;

extension type _StorageArea._(JSObject _) implements JSObject {
  external JSPromise<JSObject> get(String name);
  external JSPromise<JSAny?> set(JSObject values);
}
