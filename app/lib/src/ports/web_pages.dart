import 'dart:typed_data';
import 'dart:ui';

import '../model/web_page.dart';
import '../model/web_site.dart';

/// What the system says of the web page in a tab.
typedef WebPageState = ({
  String address,
  String title,

  /// 0 to 1; 1: all of it is there.
  double progress,
  bool back,
  bool forward,

  /// Its video has new frames.
  bool makes,

  /// A video of it covers the whole screen.
  bool full,

  /// `old`: the WebView of the system cannot take our engine; `no_https`: the site leads away from https; `certificate`: that of the site is not valid.
  String? problem,
});

/// A file that a page wants to be saved.
typedef WebFile = ({int tab, String address, String name, String type, int? bytes});

/// What our own player shows the videos of pages with, where it can: the file of the network, and the level for a video of up to so many lines, the smallest first; a larger one takes the last.
typedef FilmChoice = ({String model, List<({int lines, String level})> levels});

/// The web pages of the browser, a number for each tab. One of them is shown in a part of our window, below what Flutter draws. New frames come into their videos.
abstract interface class WebPages {
  /// Of the first page.
  Future<List<WebSite>> get sites;

  /// The address of the icon on the home screen with which the app was started, and later those that are pressed while it runs.
  Future<String?> get opened;
  Stream<String> get asked;

  /// Whether the WebView of the system can keep the pages of incognito tabs apart from the others.
  Future<bool> get keepsApart;

  /// null: the page is gone.
  Stream<(int tab, WebPageState?)> get states;

  /// The sign of the site in a tab, a PNG.
  Stream<(int tab, Uint8List)> get icons;

  /// The address of a link that a finger was held on.
  Stream<String> get pressed;

  /// A page has closed its tab, as those for a login do.
  Stream<int> get closed;
  Stream<WebFile> get files;

  /// Asked when the first video of a page of [host] plays: whether it gets new frames.
  set startsOn(bool Function(int tab, String host) starts);

  /// Asked when a page opens another one after a touch: the number of the new tab, which is shown at once.
  set onWindow(int Function(int opener) opens);

  /// [desktop]: the page for computers. [incognito] holds from the first call for a tab on.
  Future<void> open(int tab, String address, {required bool desktop, required bool incognito});

  /// null: none.
  Future<void> show(int? tab);
  Future<void> drop(int tab);

  /// Forgets what incognito tabs have left, when the last one is closed.
  Future<void> forget();

  /// These are for the tab that is shown.
  Future<void> back();
  Future<void> forward();
  Future<void> reload();
  Future<void> leaveFull();
  Future<void> setFrames(bool on);

  /// How the page looks now, a small JPEG.
  Future<Uint8List?> get picture;

  /// In logical pixels.
  Future<void> place(Rect place);

  /// Something of ours lies above the page and gets the finger.
  Future<void> cover(bool on);

  /// What the engine in the pages is to know, as RIFE Kit keeps it.
  Future<void> setSettings(Map<String, Object?> settings);

  /// null: the videos of pages get their new frames in the page itself.
  Future<void> setFilms(FilmChoice? choice);

  /// Asks the system to put an address on the home screen; [icon]: a picture that Android can read.
  Future<void> pin(String name, String address, Uint8List? icon);

  /// Into the folder for downloads; the system's number for it, null if it cannot be loaded.
  Future<int?> download(WebFile file);
  Future<List<DownloadState>> downloads(List<int> ids);

  /// false: no app for it.
  Future<bool> openDownload(int id);
  Future<void> cancelDownload(int id);

  /// All pages go.
  Future<void> close();
}

/// What others search for that begins with these words.
abstract interface class Suggestions {
  /// Empty where there is no answer.
  Future<List<String>> of(String text);
}

/// The signs of web sites as they were seen last, by host.
abstract interface class IconStore {
  Future<Uint8List?> read(String host);
  Future<void> write(String host, Uint8List icon);

  /// What the site at [address] names as its sign.
  Future<Uint8List?> fetch(String address);
}
