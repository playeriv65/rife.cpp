import 'action.dart';

/// A page of a web site in the history, among the bookmarks or in a tab of last time.
class WebPage {
  final String address, title;
  final DateTime at;
  const WebPage(this.address, this.title, this.at);

  /// null: damaged.
  static WebPage? from(Object? entry) => switch (entry) {
    {'address': final String address, 'title': final String title, 'at': final int at} => WebPage(
      address,
      title,
      DateTime.fromMillisecondsSinceEpoch(at),
    ),
    _ => null,
  };
  Json get json => {'address': address, 'title': title, 'at': at.millisecondsSinceEpoch};

  /// What a list calls it.
  String get name => title.isEmpty ? address.replaceFirst('https://', '') : title;

  bool sameDay(DateTime other) => at.year == other.year && at.month == other.month && at.day == other.day;
}

/// A file from a web site; [id] is the system's number for it.
class WebDownload {
  final int id;
  final String name, address;
  final DateTime at;
  const WebDownload(this.id, this.name, this.address, this.at);

  static WebDownload? from(Object? entry) => switch (entry) {
    {'id': final int id, 'name': final String name, 'address': final String address, 'at': final int at} => WebDownload(
      id,
      name,
      address,
      DateTime.fromMillisecondsSinceEpoch(at),
    ),
    _ => null,
  };
  Json get json => {'id': id, 'name': name, 'address': address, 'at': at.millisecondsSinceEpoch};
}

/// How far a download is: [bytes] of [whole], which is null as long as nobody knows it.
typedef DownloadState = ({int bytes, int? whole, DownloadPhase phase});

enum DownloadPhase { waiting, running, done, failed, gone }
