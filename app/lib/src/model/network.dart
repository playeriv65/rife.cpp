import 'action.dart';

/// A network that makes new frames, on this computer or ready to be downloaded: an item of `model.list` (docs/cli.md).
class Network {
  final String id;
  final String name;

  /// Of the weights, `2026-12-22`.
  final String date;
  final Availability state;

  /// Where it is; null if it is not on this computer.
  final String? file;

  /// Whether the user downloaded it.
  final bool removable;
  final bool unfinished;
  final bool recommended;
  final double megabytes;

  /// The date of the update that there is.
  final String? availableDate;

  /// The oldest version of the program that can run it, if this one cannot.
  final String? needsVersion;
  final Map<String, String> _descriptions;

  Network.fromJson(Json json)
    : id = json['id']! as String,
      name = json['name']! as String,
      date = json['date']! as String,
      state = Availability.values.firstWhere((state) => state.code == json['state']),
      file = json['file'] as String?,
      removable = json['removable'] == true,
      unfinished = json['unfinished'] == true,
      recommended = (json['tags'] as List? ?? const []).contains('recommended'),
      megabytes = (json['size_mb']! as num).toDouble(),
      availableDate = json['available_date'] as String?,
      needsVersion = json['needs_version'] as String?,
      _descriptions = {
        'en': json['description']! as String,
        for (final MapEntry(:key, :value) in (json['descriptions'] as Json? ?? const {}).entries)
          key.split('-').first: value! as String,
      };

  /// In a [language] like `zh`, else in English.
  String description(String language) => _descriptions[language] ?? _descriptions['en']!;

  /// Whether it can be downloaded now.
  bool get offered => state == Availability.available || state == Availability.update;
}

enum Availability {
  builtIn('built_in'),
  installed('installed'),
  update('update'),
  available('available'),
  needsNewerProgram('needs_newer_program');

  /// As the program calls it.
  final String code;
  const Availability(this.code);
}
