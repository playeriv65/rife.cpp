import '../model/action.dart';
import 'catalog.dart';

/// The values chosen for an action's parameters.
class Options {
  /// Parameters that come from the page and not from the options.
  static const _fromPage = {'input', 'output'};

  final RifeAction action;
  final Catalog catalog;
  final Map<String, Object?> _chosen = {};

  Options(this.action, this.catalog);

  Object? operator [](String name) {
    final param = action[name], list = catalog.lists[param?.valuesFrom];
    // What was chosen may have been removed since
    final gone = list != null && list.isNotEmpty && item(param!, _chosen[name]) == null;
    if (_chosen.containsKey(name) && !gone) return _chosen[name];
    // Where nobody chooses the program takes the first device, which is the processor if no GPU works
    return name == 'device' ? list?.firstOrNull?.id ?? param?.defaultValue : param?.defaultValue;
  }

  void operator []=(String name, Object? value) => _chosen[name] = value;

  /// The listed GPU or model that a value stands for.
  ListItem? item(Param param, Object? id) => catalog.lists[param.valuesFrom]?.where((i) => i.id == id).firstOrNull;

  /// The values to choose from.
  List<Object> values(Param param) => switch (catalog.lists[param.valuesFrom]) {
    final items? => [for (final item in items) item.id],
    null => param.values, // also for a list that has not arrived
  };

  /// The parameters with something to choose.
  Iterable<Param> get shown => action.params.where((p) => !_fromPage.contains(p.name) && values(p).length > 1);

  /// Without a device that nobody has chosen: the program may then take the processor where the GPU computes wrong pictures.
  Map<String, Object> get arguments => {
    for (final param in shown)
      if (param.name != 'device' || _chosen.containsKey('device')) param.name: ?this[param.name],
  };
}
