/// The firmware's JSON builder (`WebJSON.c`, `JSON.c`), reproduced down to
/// its fixed-size record fields.
library;

import 'package:gr2_emulator/src/wire/c_text.dart';

/// The bytes of one record array of the firmware's builder.
///
/// The firmware fills its records with unbounded `strcpy` and `sprintf`
/// calls, so a text longer than its field runs on into the bytes that
/// follow, and a later write may cut it or lose its terminator. Keeping the
/// bytes is what makes the faults of the real answers come out the same.
final class _RecordMemory {
  final List<int> _bytes = <int>[];

  void _reserve(int end) {
    while (_bytes.length < end) {
      _bytes.add(0);
    }
  }

  void setByte(int offset, int value) {
    _reserve(offset + 1);
    _bytes[offset] = value & 0xff;
  }

  int byteAt(int offset) => _bytes[offset];

  /// Copies [text] and a terminating NUL to [offset], without any bound.
  void setText(int offset, String text) {
    _reserve(offset + text.length + 1);
    for (var i = 0; i < text.length; i++) {
      _bytes[offset + i] = text.codeUnitAt(i) & 0xff;
    }
    _bytes[offset + text.length] = 0;
  }

  /// The C string that starts at [offset].
  String textAt(int offset) {
    final out = StringBuffer();
    for (var i = offset; i < _bytes.length && _bytes[i] != 0; i++) {
      out.writeCharCode(_bytes[i]);
    }
    return out.toString();
  }
}

/// A JSON object as the firmware builds and writes one
/// (research/protocol/gr2-http-api.md §3.5; `FUN_a03152ac`, the adders
/// `FUN_a0315548` to `FUN_a0315698`, the writer `FUN_a03153a0`).
///
/// **Text.** [serialize] gives `{`, a line feed, then every member as
/// `"name" : value` followed by `,` and a line feed; the last `,` and line
/// feed are replaced by a line feed and `}`. An object without members is
/// `{}`. Nothing is escaped.
///
/// **Records.** Each member is a 0x88-byte record: a type byte at +0, a
/// pointer at +4, the name at +8 (0x40 bytes) and the value's text at +0x48
/// (0x40 bytes). Names and values are copied without a bound, so a value
/// text of 0x40 bytes or more runs into the next record, whose own adder
/// then overwrites its type byte, name and value. For a quoted string of
/// `n` characters followed by an ordinary member this gives:
///
/// - `n` up to 62: the string as it is;
/// - `n` = 63: the closing quote falls on the next record's type byte and is
///   overwritten: `"<63 characters>` with no closing quote (the `key` fault
///   of §3.5);
/// - `n` of 64 and more: the same shape, cut after 63 characters.
///
/// A string that is the last member is never cut, whatever its length,
/// because no later adder touches the bytes it ran into.
///
/// \[design\] Every object starts from zeroed records. The firmware reuses
/// one static array for all answers, so bytes a long text left behind in an
/// earlier answer could in principle show in a later one; no route was found
/// that reaches that.
final class WireJsonObject {
  /// An object without members (`FUN_a0315390`), for nesting.
  new();

  /// An answer object as `FUN_a03152ac(200)` starts one: `errCode` (the
  /// integer 200) and `errMsg` (the string `OK`) already added.
  new ok() {
    addInt('errCode', 200);
    addString('errMsg', 'OK');
  }

  /// Size of one member record.
  static const int recordSize = 0x88;

  static const int _nameOffset = 8;
  static const int _valueOffset = 0x48;
  static const int _typeText = 0;
  static const int _typeArray = 1;

  final _RecordMemory _memory = _RecordMemory();
  final List<Object?> _targets = <Object?>[];

  int _begin(int type, String name, Object? target) {
    final base = _targets.length * recordSize;
    _memory
      ..setByte(base, type)
      ..setText(base + _nameOffset, cString(name));
    _targets.add(target);
    return base;
  }

  void _addText(String name, String valueText) {
    final base = _begin(_typeText, name, null);
    _memory.setText(base + _valueOffset, valueText);
  }

  /// Adds an integer, written `%d` (`FUN_a0315548`). [value] is taken as a
  /// signed 32-bit number.
  void addInt(String name, int value) => _addText(name, cFormatInt(value));

  /// Adds a string, written `"%s"` with no escaping (`FUN_a03155aa`). The
  /// text is formatted into the record's value field, with the faults
  /// described on the class when it has 63 characters or more.
  void addString(String name, String value) =>
      _addText(name, '"${cString(value)}"');

  /// Adds a boolean, written `true` or `false` (`FUN_a031560e`).
  void addBool(String name, {required bool value}) =>
      _addText(name, value ? 'true' : 'false');

  /// Adds an array (`FUN_a0315698`, record type 1). It is serialised when
  /// this object is.
  ///
  /// The firmware also stores a pointer in the record, left 0 here
  /// \[unknown\]: real addresses were not collected, and the bytes show
  /// only if a preceding string of 66 characters or more runs over them,
  /// which no route reaches.
  void addArray(String name, WireJsonArray value) {
    _begin(_typeArray, name, value);
  }

  /// The object's text as `FUN_a03153a0` writes it: a byte string with no
  /// line feed after the closing `}`.
  String serialize() {
    if (_targets.isEmpty) return '{}';
    final out = StringBuffer('{\n');
    for (var i = 0; i < _targets.length; i++) {
      if (i != 0) out.write(',\n');
      final base = i * recordSize;
      out
        ..write('"')
        ..write(_memory.textAt(base + _nameOffset))
        ..write('" : ');
      final target = _targets[i];
      switch (_memory.byteAt(base)) {
        case _typeArray:
          out.write((target! as WireJsonArray).serialize());
        default:
          out.write(_memory.textAt(base + _valueOffset));
      }
    }
    out.write('\n}');
    return out.toString();
  }
}

/// A JSON array as the firmware builds and writes one
/// (research/protocol/gr2-http-api.md §3.5; `FUN_a0315398`, the adders
/// `FUN_a03156bc`, `FUN_a03156ea`, `FUN_a031570a`, the writer
/// `FUN_a03154a4`).
///
/// [serialize] gives `[`, the elements joined by `,` without spaces, `]`;
/// an array without elements is `[]`.
///
/// Each element is a 0x20-byte record: a type byte at +0, a pointer at +4
/// and the element's text at +8 (0x18 bytes), filled without a bound like
/// the records of [WireJsonObject]. A quoted string therefore survives up
/// to 22 characters when another string or number follows it; at 23 its
/// closing quote is lost, and longer ones are cut after 23 characters. The
/// longest list value of firmware 3.00 has 20.
final class WireJsonArray {
  /// An array without elements.
  new();

  /// An array of the given strings, each added with [addString].
  new ofStrings(Iterable<String> values) {
    values.forEach(addString);
  }

  /// An array of the given integers, each added with [addInt].
  new ofInts(Iterable<int> values) {
    values.forEach(addInt);
  }

  /// Size of one element record.
  static const int recordSize = 0x20;

  static const int _textOffset = 8;
  static const int _typeText = 0;
  static const int _typeObject = 2;

  final _RecordMemory _memory = _RecordMemory();
  final List<WireJsonObject?> _targets = <WireJsonObject?>[];

  void _addText(String text) {
    final base = _targets.length * recordSize;
    _memory
      ..setByte(base, _typeText)
      ..setText(base + _textOffset, text);
    _targets.add(null);
  }

  /// Adds a string, written `"%s"` with no escaping (`FUN_a03156bc`).
  void addString(String value) => _addText('"${cString(value)}"');

  /// Adds an integer, written `%d` (`FUN_a03156ea`).
  void addInt(int value) => _addText(cFormatInt(value));

  /// Adds an object (`FUN_a031570a`, record type 2), serialised when this
  /// array is. Its pointer word is left 0, as for
  /// [WireJsonObject.addArray].
  void addObject(WireJsonObject value) {
    _memory.setByte(_targets.length * recordSize, _typeObject);
    _targets.add(value);
  }

  /// The array's text as `FUN_a03154a4` writes it.
  String serialize() {
    if (_targets.isEmpty) return '[]';
    final out = StringBuffer('[');
    for (var i = 0; i < _targets.length; i++) {
      if (i != 0) out.write(',');
      final base = i * recordSize;
      if (_memory.byteAt(base) == _typeObject) {
        out.write(_targets[i]!.serialize());
      } else {
        out.write(_memory.textAt(base + _textOffset));
      }
    }
    out.write(']');
    return out.toString();
  }
}
