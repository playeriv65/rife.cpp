import 'dart:async';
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
  ExtensionStore(this._name) {
    _changed.addListener(
      (JSObject all) {
        final text = ((all.dartify()! as Map)[_name] as Map?)?['newValue'] as String?;
        if (text != null && !_own.remove(text)) _changes.add(jsonDecode(text) as Json);
      }.toJS,
    );
  }

  final _own = <String>[]; // written here, and not yet told by the browser, which tells everybody
  final _changes = StreamController<Json>.broadcast();

  /// What the panel in another page, or a second home page, has written.
  Stream<Json> get changes => _changes.stream;

  @override
  Future<Json> read() async {
    final all = (await _storage.get(_name).toDart).dartify()! as Map;
    return jsonDecode(all[_name] as String? ?? '{}') as Json;
  }

  @override
  Future<void> write(Json values) async {
    final text = jsonEncode(values);
    if (text == jsonEncode(await read())) return; // of that the browser tells nothing
    _own.add(text);
    await _storage.set({_name: text}.jsify()! as JSObject).toDart;
  }
}

/// What was written down about the videos on the pages of others (web/extension/records.js), for a report.
Future<String> videosOfPages() async => ((await _send({'ask': 'records'}.jsify()!).toDart) as JSString?)?.toDart ?? '';

@JS('chrome.storage.local')
external _StorageArea get _storage;

@JS('chrome.storage.local.onChanged')
external _Event get _changed;

extension type _Event._(JSObject _) implements JSObject {
  external void addListener(JSFunction told);
}

extension type _StorageArea._(JSObject _) implements JSObject {
  external JSPromise<JSObject> get(String name);
  external JSPromise<JSAny?> set(JSObject values);
}

/// Asks the service worker (`everywhere` in web/extension/background.js), which writes into the store what the user has answered.
void showEverywhere(bool on) => _send({'ask': 'everywhere', 'value': on}.jsify()!);

@JS('chrome.runtime.sendMessage')
external JSPromise<JSAny?> _send(JSAny message);
