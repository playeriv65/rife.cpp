/// Where the log is kept: a folder of bounded size, or the storage of a page. The oldest lines go first.
abstract interface class LogStore {
  /// Adds [text] at the end, before it returns: what comes next may be the crash that it explains.
  void add(String text);

  /// Everything, the oldest first.
  String read();

  /// Whether another window of this program writes into it too.
  bool get shared;
}
