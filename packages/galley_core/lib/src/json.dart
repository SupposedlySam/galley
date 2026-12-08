/// Strict readers for the JSON Galley writes and reads back.
///
/// Every format Galley stores (a frame tree, a mark, an answer) is read through these. A missing
/// or mistyped field throws a [FormatException] that names the field. It is never defaulted: a
/// tree read with a defaulted rect would re-anchor a mark onto the wrong widget and report it as
/// Exact. That failure looks like success, which is the worst kind (DESIGN.md, "An unknown is
/// never nothing").
library;

import 'dart:async';

/// A JSON object.
typedef JsonMap = Map<String, Object?>;

/// Reads typed fields out of one JSON object, naming [context] in every error.
extension type const JsonReader._(({JsonMap map, String context, JsonReads? reads}) _r) {
  /// Reads [value] as an object, or throws naming [context].
  factory JsonReader(Object? value, String context) {
    if (value is! Map<String, Object?>) {
      throw FormatException('$context: expected an object, got ${_kind(value)}');
    }
    return JsonReader._((map: value, context: context, reads: JsonReads._current?.._seen(value)));
  }

  /// The required string at [key].
  String string(String key) => _required<String>(key, 'a string');

  /// The string at [key], or null when the key is absent or null.
  String? optionalString(String key) => _optional<String>(key, 'a string');

  /// The integer at [key], or null when the key is absent or null.
  int? optionalInteger(String key) => _optional<int>(key, 'an integer');

  /// The required integer at [key].
  int integer(String key) => _required<int>(key, 'an integer');

  /// The required boolean at [key].
  bool boolean(String key) => _required<bool>(key, 'a boolean');

  /// The required number at [key], as a double.
  double number(String key) => _required<num>(key, 'a number').toDouble();

  /// The required nested value at [key], parsed by [parse] with this field's context.
  ///
  /// [parse] is a type's own `fromJson(Object? json, String context)`, so a nested type reads
  /// the same way standalone and inside another.
  T read<T>(String key, T Function(Object? json, String context) parse) {
    _mark(key);
    if (!_r.map.containsKey(key) || _r.map[key] == null) {
      throw FormatException('${_r.context}.$key: missing');
    }
    return parse(_r.map[key], '${_r.context}.$key');
  }

  /// The nested value at [key] parsed by [parse], or null when the key is absent or null.
  T? readOptional<T>(String key, T Function(Object? json, String context) parse) {
    _mark(key);
    final value = _r.map[key];
    return value == null ? null : parse(value, '${_r.context}.$key');
  }

  /// The required list at [key], each element parsed by [parse] with its own context.
  List<T> readList<T>(String key, T Function(Object? json, String context) parse) => [
    for (final (i, v) in list(key).indexed) parse(v, '${_r.context}.$key[$i]'),
  ];

  /// The list at [key], each element parsed by [parse], or null when the key is absent or
  /// null. An empty list is an empty list, not an absent one.
  List<T>? readOptionalList<T>(String key, T Function(Object? json, String context) parse) {
    _mark(key);
    return _r.map[key] == null ? null : readList(key, parse);
  }

  /// The required list at [key].
  List<Object?> list(String key) => _required<List<Object?>>(key, 'a list');

  /// The required list of integers at [key].
  List<int> integers(String key) {
    final values = list(key);
    return [
      for (final (i, v) in values.indexed)
        if (v is int)
          v
        else
          throw FormatException('${_r.context}.$key[$i]: expected an integer, got ${_kind(v)}'),
    ];
  }

  /// The required UTC ISO 8601 time at [key]. A time without a zone is refused: read as local,
  /// it would sort a reviewer's mark before the answer to it.
  DateTime utcTime(String key) {
    final source = string(key);
    final time = DateTime.tryParse(source);
    if (time == null || !time.isUtc) {
      throw FormatException('${_r.context}.$key: expected a UTC ISO 8601 time, got "$source"');
    }
    return time;
  }

  /// The UTC time at [key] as [utcTime] reads it, or null when the key is absent or null.
  DateTime? optionalUtcTime(String key) => optionalString(key) == null ? null : utcTime(key);

  /// The context this reader names in its errors, such as `tree.nodes[3]`.
  String get context => _r.context;

  void _mark(String key) => _r.reads?._mark(_r.map, key);

  T _required<T>(String key, String expected) {
    _mark(key);
    if (!_r.map.containsKey(key)) {
      throw FormatException('${_r.context}.$key: missing, expected $expected');
    }
    final value = _r.map[key];
    if (value is! T) {
      throw FormatException('${_r.context}.$key: expected $expected, got ${_kind(value)}');
    }
    return value;
  }

  T? _optional<T>(String key, String expected) {
    _mark(key);
    final value = _r.map[key];
    if (value == null) return null;
    if (value is! T) {
      throw FormatException('${_r.context}.$key: expected $expected or null, got ${_kind(value)}');
    }
    return value as T;
  }
}

/// Which fields of which objects every [JsonReader] read, while [record] runs: so that a field
/// nothing read, such as a misspelt `semantics_label`, can be named rather than ignored.
///
/// What is known is what the readers read, not a list kept beside them: a list would drift from
/// the readers, and a field a reader learnt would be refused by the check until someone
/// remembered the list. The cost is that a value read other than through a [JsonReader] is
/// reported as unread, so a round Galley wrote is checked to have none (`round_check_test.dart`,
/// and the Flutter round in `packer_test.dart`).
///
/// Found through the zone [record] runs in, so the readers take no extra parameter. A reader
/// outside [record] records nothing and costs one zone lookup per object.
final class JsonReads {
  /// Records nothing yet.
  JsonReads();

  static JsonReads? get _current => Zone.current[#galley.jsonReads] as JsonReads?;

  final _read = Map<JsonMap, Set<String>>.identity();

  /// Runs [body], recording what the readers it runs read.
  Future<T> record<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {#galley.jsonReads: this});

  void _seen(JsonMap map) => _read.putIfAbsent(map, () => {});

  void _mark(JsonMap map, String key) => (_read[map] ??= {}).add(key);

  /// The fields within [json] that no reader read, each as a path from [context], such as
  /// `trees/a.json: nodes[2].semantics_label`.
  ///
  /// Only objects a reader looked at are judged: a field whose value was read whole (a string,
  /// a list of strings) is not looked into. An object reached through a field that was read,
  /// and never itself given to a reader, is reported whole, as its context with nothing after:
  /// its reader did not use a [JsonReader], so it is not known what it read.
  List<String> unread(Object? json, String context) {
    final found = <String>[];
    void walk(Object? value, String path) {
      switch (value) {
        case final JsonMap map:
          final read = _read[map];
          if (read == null) {
            found.add('$path (not read through a JsonReader)');
            return;
          }
          for (final MapEntry(:key, value: v) in map.entries) {
            final at = path.endsWith(': ') ? '$path$key' : '$path.$key';
            if (read.contains(key)) {
              if (v is JsonMap || v is List) walk(v, at);
            } else {
              found.add(at);
            }
          }
        case final List<Object?> list:
          for (final (i, v) in list.indexed) {
            if (v is JsonMap || v is List) walk(v, '$path[$i]');
          }
      }
    }

    walk(json, '$context: ');
    return found;
  }
}

String _kind(Object? value) => switch (value) {
  null => 'null',
  String() => 'a string',
  int() => 'an integer',
  num() => 'a number',
  bool() => 'a boolean',
  List<Object?>() => 'a list',
  Map<Object?, Object?>() => 'an object',
  _ => value.runtimeType.toString(),
};
