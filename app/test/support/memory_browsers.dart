import 'package:rife_panel/src/model/found_browser.dart';
import 'package:rife_panel/src/ports/browsers.dart';

/// Browsers that do nothing; the test says what they answer.
class MemoryBrowsers implements Browsers {
  List<FoundBrowser> all = const [
    FoundBrowser(BrowserKind.chrome, r'C:\Program Files\Google\Chrome\Application\chrome.exe'),
    FoundBrowser(BrowserKind.edge, r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'),
  ];
  Placed state = Placed.nowhere;

  /// Why nothing can be written.
  Exception? failure;

  /// What was opened, with the page.
  final List<(BrowserKind, String?)> opened = [];

  void Function(BrowserKind)? heard;

  @override
  String get folder => r'C:\Users\me\AppData\Roaming\RIFE Kit\extension';

  @override
  Future<List<FoundBrowser>> find() async => all;

  @override
  Future<Placed> placed() async => state;

  @override
  Future<void> place() async {
    if (failure case final failure?) throw failure;
    state = Placed.current;
  }

  @override
  Future<Future<void> Function()> listen(void Function(BrowserKind) heard) async {
    this.heard = heard;
    return () async => this.heard = null;
  }

  @override
  Future<void> open(FoundBrowser browser, [String? page]) async => opened.add((browser.kind, page));
}
