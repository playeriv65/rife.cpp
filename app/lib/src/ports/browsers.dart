import '../model/found_browser.dart';

/// The extension in the folder from which browsers load it: not there, of an earlier version of this program, or as this one brings it.
enum Placed { nowhere, old, current }

/// The browsers on this computer, and our extension for them. A person puts it into the browser there; no program can do that.
abstract interface class Browsers {
  /// Those that can have it; none if this program came without the extension.
  Future<List<FoundBrowser>> find();

  /// Where the extension lies for as long as a browser uses it.
  String get folder;
  Future<Placed> placed();

  /// Puts it there, or makes it current.
  Future<void> place();

  /// Tells [heard] whenever a browser has loaded the extension from [folder], until the function that it returns is called.
  Future<Future<void> Function()> listen(void Function(BrowserKind) heard);

  /// Opens a new window of [browser], with this [page] of the web or empty.
  Future<void> open(FoundBrowser browser, [String? page]);
}
