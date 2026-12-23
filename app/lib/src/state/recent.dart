import '../model/action.dart';
import 'preferences.dart';

/// A video that was played: how far, is [position]; 0 after its end.
typedef Seen = ({String address, String title, Duration position, Duration duration});

/// The videos that were played last, the newest first. mpv keeps where each goes on; here is what a list shows.
class Recent {
  static const _longest = 30;
  final Preferences _preferences;
  Recent(this._preferences);

  List<Json> get _entries => [
    for (final entry in _preferences['recent'] as List<Object?>? ?? const [])
      if (entry case {'address': String(), 'title': String(), 'position': int(), 'duration': int()}) entry as Json,
  ];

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
        ..._entries.where((entry) => entry['address'] != address),
      ].take(_longest).toList();

  void remove(String address) =>
      _preferences['recent'] = _entries.where((entry) => entry['address'] != address).toList();
}
