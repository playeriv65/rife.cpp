// Players of the user and what setting them up changes, as `rife player.*` says it (docs/cli.md).

import 'action.dart';

enum SetupState { ready, setUp, update, unfinished, needs, impossible }

/// What a player was set up with.
class PlayerSetup {
  final String level;

  /// Whether every video gets new frames, or only after the key.
  final bool always;

  /// They turn new frames on and off and show what they do; empty: all of ours have another function there.
  final String key, statusKey;

  PlayerSetup.fromJson(Json json)
    : level = json['level']! as String,
      always = json['start'] == 'always',
      key = json['key']! as String,
      statusKey = json['status_key']! as String;
}

class FoundPlayer {
  /// Its folder.
  final String id;
  final String name;

  /// `mpv_lazy`, `mpv`, `potplayer` ...
  final String kind;
  final SetupState state;

  /// Why it cannot be set up.
  final String? reason;

  /// Scripts for new frames that it starts with every video already.
  final List<String> others;
  final PlayerSetup? setup;

  FoundPlayer.fromJson(Json json)
    : id = json['id']! as String,
      name = json['name']! as String,
      kind = json['kind']! as String,
      state = switch (json['state']) {
        'ready' => SetupState.ready,
        'set_up' => SetupState.setUp,
        'update' => SetupState.update,
        'unfinished' => SetupState.unfinished,
        'needs' => SetupState.needs,
        _ => SetupState.impossible,
      },
      reason = json['reason'] as String?,
      others = (json['others'] as List? ?? const []).cast(),
      setup = switch (json['setup']) {
        final Json setup => PlayerSetup.fromJson(setup),
        _ => null,
      };

  /// Whether new frames are turned on in its menu; else a key does it.
  bool get hasMenu => kind == 'potplayer';
}

/// What happens to one file, or to the settings that a player keeps elsewhere.
class FileChange {
  final String file;

  /// `add`, `replace`, `edit`, `remove`, `restore` or `settings`.
  final String change;

  /// Lines, of `edit` and `settings`.
  final List<String> added, removed;

  /// Whether somebody else has changed it since, which is lost.
  final bool changedSince;

  FileChange.fromJson(Json json)
    : file = json['file']! as String,
      change = json['change']! as String,
      added = (json['added'] as List? ?? const []).cast(),
      removed = (json['removed'] as List? ?? const []).cast(),
      changedSince = json['changed_since'] == true;

  static List<FileChange> listOf(Json result) => [
    for (final change in (result['changes']! as List).cast<Json>()) FileChange.fromJson(change),
  ];
}
