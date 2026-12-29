import 'package:path/path.dart' as p;

import '../model/action.dart';
import 'preferences.dart';

/// A video that was played: how far, is [position]; 0 after its end.
typedef Seen = ({String address, String title, Duration position, Duration duration});

/// The videos that were played last, the newest first. mpv keeps where each goes on; here is what a list shows.
class Recent {
  static const _longest = 30;
  final Preferences _preferences;
  Recent(this._preferences);

  /// The same for one file in every way to write it.
  static String _place(String address) => switch (Uri.tryParse(address)) {
    Uri(scheme: 'file') && final file => p.canonicalize(file.toFilePath()),
    _ when address.contains('://') => address,
    _ => p.canonicalize(address),
  };
  static bool same(String one, String other) => _place(one) == _place(other);

  List<Json> get _entries {
    final places = <String>{};
    return [
      for (final entry in _preferences['recent'] as List<Object?>? ?? const [])
        if (entry case {'address': final String address, 'title': String(), 'position': int(), 'duration': int()}
            when places.add(_place(address)))
          entry as Json,
    ];
  }

  List<Seen> get all => [
    for (final entry in _entries)
      (
        address: entry['address']! as String,
        title: entry['title']! as String,
        position: Duration(seconds: entry['position']! as int),
        duration: Duration(seconds: entry['duration']! as int),
      ),
  ];

  void add(String address, {required String title, required Duration position, required Duration duration}) =>
      _preferences['recent'] = [
        {'address': address, 'title': title, 'position': position.inSeconds, 'duration': duration.inSeconds},
        ..._entries.where((entry) => !same(entry['address']! as String, address)),
      ].take(_longest).toList();

  /// Leaves out the films of other apps (`content://`) that this one may not read any more; [readable] says which of them it may.
  Future<void> check(Future<List<String>> Function(List<String> addresses) readable) async {
    final given = [
      for (final (:address, title: _, position: _, duration: _) in all)
        if (address.startsWith('content://')) address,
    ];
    if (given.isEmpty) return;
    final may = {...await readable(given)};
    given.where((address) => !may.contains(address)).forEach(remove);
  }

  void remove(String address) =>
      _preferences['recent'] = _entries.where((entry) => !same(entry['address']! as String, address)).toList();
}
