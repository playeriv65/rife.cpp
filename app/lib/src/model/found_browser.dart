/// Browsers that load our extension from a folder.
enum BrowserKind {
  chrome('Chrome', 'chrome.exe', 'chrome://extensions'),
  edge('Microsoft Edge', 'msedge.exe', 'edge://extensions');

  final String label;

  /// Its file, under which Windows knows where it is.
  final String program;

  /// Its page of extensions. No other program can open that: the browser shows an empty page instead.
  final String page;
  const BrowserKind(this.label, this.program, this.page);
}

class FoundBrowser {
  final BrowserKind kind;

  /// Where it is.
  final String program;
  const FoundBrowser(this.kind, this.program);
}
