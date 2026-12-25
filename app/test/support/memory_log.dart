import 'package:rife_panel/src/ports/log_store.dart';

class MemoryLog implements LogStore {
  String text = '';
  @override
  bool shared = false;

  @override
  void add(String text) => this.text += text;
  @override
  String read() => text;
}
