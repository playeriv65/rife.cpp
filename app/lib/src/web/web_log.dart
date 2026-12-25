import 'package:web/web.dart';

import '../ports/log_store.dart';

/// Under a name in the storage of the site, which has room for little.
class WebLog implements LogStore {
  static const _most = 100000;
  final String _name;
  String _text;
  WebLog(this._name) : _text = window.localStorage.getItem(_name) ?? '';

  @override
  void add(String text) {
    _text += text;
    if (_text.length > _most) _text = _text.substring(_text.indexOf('\n', _text.length - _most ~/ 2) + 1);
    try {
      window.localStorage.setItem(_name, _text);
    } on Object {
      // Full, or not allowed: it is there until the page is closed
    }
  }

  @override
  String read() => _text;

  /// Another tab may be open, which the page does not find out; hidden ones have no say (Log).
  @override
  bool get shared => false;
}
