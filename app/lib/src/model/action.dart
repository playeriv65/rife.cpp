// The actions of the program `rife` and their parameters, as `rife actions` describes them (docs/cli.md).

typedef Json = Map<String, Object?>;

/// Something `rife` can do.
class RifeAction {
  final String id;
  final List<Param> params;
  const RifeAction(this.id, this.params);

  factory RifeAction.fromJson(Json json) {
    final schema = json['parameters'] as Json;
    return RifeAction(json['id'] as String, [
      for (final MapEntry(:key, :value) in (schema['properties'] as Json).entries)
        if ((value as Json)['advanced'] != true) Param.fromJson(key, value),
    ]);
  }

  Param? operator [](String name) => params.where((p) => p.name == name).firstOrNull;
}

/// A parameter of an action, from its JSON Schema.
class Param {
  final String name;
  final String description;
  final bool isNumber;
  final Object? defaultValue;

  /// The values to offer.
  final List<Object> values;

  /// Whether any number can be given; a default means that one of [values] is meant.
  bool get isFree => isNumber && defaultValue == null;

  /// The action that lists the values, such as `device.list`.
  final String? valuesFrom;

  const Param(
    this.name, {
    this.description = '',
    this.isNumber = false,
    this.defaultValue,
    this.values = const [],
    this.valuesFrom,
  });

  factory Param.fromJson(String name, Json schema) => Param(
    name,
    description: schema['description'] as String? ?? '',
    isNumber: const ['number', 'integer'].contains(schema['type']),
    defaultValue: schema['default'],
    values: ((schema['enum'] ?? schema['examples'] ?? const []) as List).cast(),
    valuesFrom: schema['values_from'] as String?,
  );
}

/// An entry of a `*.list` action: a GPU, a model, a codec.
class ListItem {
  final String id;
  final String name;

  /// For models: whether it is still in training.
  final bool unfinished;

  const ListItem(this.id, this.name, {this.unfinished = false});

  factory ListItem.fromJson(Json json) =>
      ListItem(json['id'] as String, json['name'] as String, unfinished: json['unfinished'] as bool? ?? false);
}
