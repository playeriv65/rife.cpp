import 'dart:js_interop';

import 'package:web/web.dart';

import '../ports/log_store.dart';

/// The one log of the page (web/src/log.ts), which also has what the browser and its GPU say. index.html has loaded it already.
class WebLog implements LogStore {
  final _Page _page;
  WebLog._(this._page);

  static Future<WebLog> open() async => WebLog._(
    _Page._(await importModule(Uri.parse(document.baseURI).resolve('engine/log.js').toString().toJS).toDart),
  );

  /// The browser, and the device where it says which one it is.
  Future<String> system() async => (await _page.system().toDart).toDart;

  /// [clean] goes over what the page itself writes.
  void cleanWith(String Function(String) clean) => _page.cleanWith(((String text) => clean(text)).toJS);

  /// The log over the page (`?log`) gets a button that calls [open] with what to call when the sheet is closed.
  void onSend(void Function(void Function() closed) open) =>
      _page.onSend(((JSFunction closed) => open(() => closed.callAsFunction())).toJS);

  @override
  void add(String text) => _page.add(text);

  @override
  String read() => _page.read();

  /// Another tab may be open, which the page does not find out; hidden ones have no say (Log).
  @override
  bool get shared => false;
}

extension type _Page._(JSObject _) implements JSObject {
  external void add(String text);
  external String read();
  external JSPromise<JSString> system();
  external void cleanWith(JSFunction clean);
  external void onSend(JSFunction open);
}
