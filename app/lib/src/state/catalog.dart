import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../ports/rife.dart';

/// What the program offers on this computer: its actions, and the GPUs, models and codecs they take. The lists arrive one
/// after the other, as trying every encoder takes seconds. One that fails is empty, and the actions that need it say why when
/// they run: without a GPU a video can still be cut.
class Catalog extends ChangeNotifier {
  final Map<String, RifeAction> actions;
  final Map<String, List<ListItem>> lists = {};

  Catalog(this.actions);

  static Future<Catalog> load(Rife rife) async {
    final result = await rife.run('actions', const {});
    final actions = [for (final action in result['actions'] as List) RifeAction.fromJson(action as Json)];
    final catalog = Catalog({for (final action in actions) action.id: action});
    for (final list in {for (final action in actions) ...action.params.map((p) => p.valuesFrom).nonNulls}) {
      unawaited(catalog.reload(rife, list));
    }
    return catalog;
  }

  /// Asks for a list again, after something was added or removed.
  Future<void> reload(Rife rife, String list) async {
    try {
      final result = await rife.run(list, const {});
      lists[list] = [for (final item in result['items'] as List) ListItem.fromJson(item as Json)];
    } on RifeException {
      lists[list] = const [];
    }
    notifyListeners();
  }
}
