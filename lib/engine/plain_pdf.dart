/// A finished PDF as plain data, for the few things PDFium has no function for, or can't do without harm: locking,
/// removing hidden details, and changing part of a page while leaving the rest exactly as it was written.
///
/// PDFium always saves a regular file, one object after another with a simple index. This reads only that, which keeps it
/// small. It is not a general PDF parser.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';

import 'native.dart' show EngineException;

/// Dictionaries are maps from raw names, arrays are lists, and everything without inner structure is a [PdfAtom].
class PdfAtom {
  const PdfAtom(this.text);

  /// Exactly as written: a number, `true`, `null`, or a name with its slash.
  final String text;
  @override
  String toString() => text;
}

class PdfRef {
  const PdfRef(this.number);
  final int number;
}

class PdfText {
  const PdfText(this.bytes);
  final Uint8List bytes;

  /// The characters, for text meant to be read by people.
  String get words {
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return String.fromCharCodes([for (var i = 2; i + 1 < bytes.length; i += 2) bytes[i] << 8 | bytes[i + 1]]);
    }
    return latin1.decode(bytes);
  }

  static PdfText of(String words) => PdfText(
    Uint8List.fromList([
      0xFE,
      0xFF,
      for (final u in words.codeUnits) ...[u >> 8, u & 0xFF],
    ]),
  );
}

class PdfData {
  PdfData(this.dict, this.bytes);

  /// [plain] bytes, packed for storing.
  factory PdfData.pack(Uint8List plain, [Map<String, Object> dict = const {}]) => PdfData(
    {...dict, '/Filter': const PdfAtom('/FlateDecode')}..remove('/DecodeParms'),
    Uint8List.fromList(zlib.encode(plain)),
  );

  final Map<String, Object> dict;
  Uint8List bytes;
}

/// One instruction of a page: what to do, what with, and where it stands in the code.
class PdfOp {
  const PdfOp(this.name, this.args, this.start, this.end);
  final String name;
  final List<Object> args;
  final int start, end;

  double number(int i) => i < args.length ? asNumber(args[i]) : 0;
  @override
  String toString() => '$name $args';
}

double asNumber(Object? value) => value is PdfAtom ? double.tryParse(value.text) ?? 0 : 0;

/// A file being written, which knows how far it is.
class _Out {
  _Out(this._file);
  final RandomAccessFile _file;
  final _waiting = BytesBuilder(copy: false);
  var _written = 0;

  int get length => _written + _waiting.length;

  void add(Uint8List bytes) {
    _waiting.add(bytes);
    if (_waiting.length > 1 << 20) empty();
  }

  void empty() {
    _written += _waiting.length;
    _file.writeFromSync(_waiting.takeBytes());
  }
}

class PlainPdf {
  PlainPdf._(this._head, this.objects, this.trailer);

  factory PlainPdf.parse(Uint8List bytes) => _Parser(bytes).read();

  final Uint8List _head;

  /// By object number: a map, list, [PdfData] or simple value.
  final Map<int, Object> objects;
  final Map<String, Object> trailer;

  Object? resolve(Object? value) => value is PdfRef ? objects[value.number] : value;

  /// The dictionary behind [value], whether it stands alone, belongs to a stream or is pointed to.
  Map<String, Object>? dictOf(Object? value) => switch (resolve(value)) {
    final Map<String, Object> m => m,
    PdfData(:final dict) => dict,
    _ => null,
  };

  Map<String, Object> get root => dictOf(trailer['/Root'])!;

  /// The object numbers of the pages, in reading order.
  List<int> get pageNumbers {
    final found = <int>[], seen = <int>{};
    void walk(Object? node) {
      if (node is! PdfRef || !seen.add(node.number)) return;
      final dict = dictOf(node), kids = resolve(dict?['/Kids']);
      if (kids is List<Object>) {
        kids.forEach(walk);
      } else if (dict != null) {
        found.add(node.number);
      }
    }

    walk(root['/Pages']);
    return found;
  }

  /// What the page says about [key], or failing that, the groups of pages it is in.
  Object? inherited(Map<String, Object> page, String key) {
    var depth = 0;
    for (Map<String, Object>? at = page; at != null && depth++ < 50; at = dictOf(at['/Parent'])) {
      if (resolve(at[key]) case final value?) return value;
    }
    return null;
  }

  /// The bytes of [data] as they were before packing, or null if that takes something we don't read.
  Uint8List? unpack(PdfData data) {
    final named = resolve(data.dict['/Filter']);
    // Some say that the bytes are as they are, which is what they are when nothing is said.
    bool isPlain(Object? how) => how is! Map<String, Object> || '${resolve(how['/Predictor']) ?? 1}' == '1';
    final how = resolve(data.dict['/DecodeParms']);
    if (how is List<Object> ? !how.map(resolve).every(isPlain) : !isPlain(how)) return null;
    try {
      List<int> bytes = data.bytes;
      for (final f in named is List<Object> ? named.map(resolve) : [?named]) {
        switch ('$f') {
          case '/FlateDecode' || '/Fl':
            bytes = zlib.decode(bytes);
          case '/ASCII85Decode' || '/A85':
            bytes = _ascii85(bytes);
          default:
            return null;
        }
      }
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  /// [value] as it would be written in a file.
  static Uint8List encode(Object value) {
    final out = BytesBuilder();
    _put(out, value, null);
    return out.takeBytes();
  }

  int? _next;

  /// Adds an object and returns the way to point at it.
  PdfRef add(Object value) {
    final number = _next ??= objects.keys.fold(0, max) + 1;
    _next = number + 1;
    objects[number] = value;
    return PdfRef(number);
  }

  /// Copies [value] and all it points at from another file.
  Object graft(PlainPdf from, Object value) {
    final moved = <int, PdfRef>{};
    Object copy(Object v) => switch (v) {
      final Map<String, Object> m => {for (final e in m.entries) e.key: copy(e.value)},
      final List<Object> l => <Object>[for (final x in l) copy(x)],
      PdfData(:final dict, :final bytes) => PdfData(copy(dict) as Map<String, Object>, bytes),
      PdfRef(:final number) =>
        moved[number] ??
            () {
              // Known before its contents are, as things may point back at each other.
              final ref = moved[number] = add(const PdfAtom('null'));
              objects[ref.number] = copy(from.objects[number] ?? const PdfAtom('null'));
              return ref;
            }(),
      _ => v,
    };
    return copy(value);
  }

  /// Throws away everything the document no longer points at.
  void dropUnused() {
    final seen = <int>{}, left = <Object>[trailer];
    while (left.isNotEmpty) {
      switch (left.removeLast()) {
        case final Map<String, Object> m:
          left.addAll(m.values);
        case final List<Object> l:
          left.addAll(l);
        case PdfData(:final dict):
          left.add(dict);
        case PdfRef(:final number):
          if (seen.add(number) && objects[number] != null) left.add(objects[number]!);
      }
    }
    objects.removeWhere((number, _) => !seen.contains(number));
  }

  /// Writes the file to [path], bit by bit, because a large scan may not fit into a phone's memory twice. Every string and
  /// stream goes through [seal], except in the object [open].
  ///
  /// [tight] packs the small things together and the rest by itself, which any reader since 2003 understands. We can't
  /// read that back, so it is for files that are finished.
  void save(String path, {Uint8List Function(Uint8List data)? seal, int? open, bool tight = false}) {
    final file = File(path).openSync(mode: FileMode.write);
    try {
      final out = _Out(file);
      _write(out, seal, open, tight);
      out.empty();
      file.flushSync();
    } finally {
      file.closeSync();
    }
  }

  void _write(_Out out, Uint8List Function(Uint8List data)? seal, int? open, bool tight) {
    out.add(tight ? _newerHead : _head);
    final offsets = <int, int>{};
    void put(int number, Object value, Uint8List Function(Uint8List)? s) {
      offsets[number] = out.length;
      out.add(ascii.encode('$number 0 obj\r\n'));
      if (value is PdfData) {
        final data = s == null ? value.bytes : s(value.bytes);
        final head = BytesBuilder();
        _put(head, {...value.dict, '/Length': PdfAtom('${data.length}')}, s);
        out
          ..add(head.takeBytes())
          ..add(ascii.encode('stream\r\n'))
          ..add(data)
          ..add(ascii.encode('\r\nendstream'));
      } else {
        final body = BytesBuilder();
        _put(body, value, s);
        out.add(body.takeBytes());
      }
      out.add(ascii.encode('\r\nendobj\r\n'));
    }

    final numbers = objects.keys.toList()..sort(), small = <int>[];
    for (final number in numbers) {
      final value = objects[number]!;
      if (tight && value is! PdfData && number != open) {
        small.add(number);
      } else {
        put(number, tight && value is PdfData ? _packed(value) : value, number == open ? null : seal);
      }
    }
    if (tight) {
      return _writeTightIndex(out, offsets, small, (number, value) => put(number, value, seal));
    }
    final index = out.length, last = offsets.keys.fold(0, max);
    final table = StringBuffer('xref\r\n0 ${last + 1}\r\n0000000000 65535 f\r\n');
    for (var i = 1; i <= last; i++) {
      final at = offsets[i];
      table.write(at == null ? '0000000000 65535 f\r\n' : '${'$at'.padLeft(10, '0')} 00000 n\r\n');
    }
    out.add(ascii.encode('${table}trailer\r\n'));
    final end = BytesBuilder();
    _put(end, {...trailer, '/Size': PdfAtom('${last + 1}')}, null);
    out
      ..add(end.takeBytes())
      ..add(ascii.encode('\r\nstartxref\r\n$index\r\n%%EOF\r\n'));
  }

  /// Packing things together came with PDF 1.5.
  Uint8List get _newerHead =>
      Uint8List.fromList(latin1.encode(latin1.decode(_head).replaceFirst(RegExp(r'%PDF-1\.[0-4]'), '%PDF-1.5')));

  static PdfData _packed(PdfData data) {
    // Descriptions of a file stay readable for tools that only look for them.
    if (data.bytes.length < 100 || data.dict.keys.any(const {'/Filter', '/F'}.contains)) return data;
    if ('${data.dict['/Type']}' == '/Metadata') return data;
    final packed = PdfData.pack(data.bytes, data.dict);
    return packed.bytes.length < data.bytes.length ? packed : data;
  }

  /// Writes the objects [small], many to a stream, and then where everything is: at one of [offsets], or in a stream.
  void _writeTightIndex(_Out out, Map<int, int> offsets, List<int> small, void Function(int number, Object value) put) {
    PdfAtom atom(Object value) => PdfAtom('$value');
    final homes = <int, (int stream, int index)>{};
    var last = objects.keys.fold(0, max);
    for (final group in small.slices(200)) {
      final index = StringBuffer(), all = BytesBuilder(), home = ++last;
      for (final (i, number) in group.indexed) {
        index.write('$number ${all.length} ');
        _put(all, objects[number]!, null);
        all.addByte(10);
        homes[number] = (home, i);
      }
      final data = Uint8List.fromList([...ascii.encode('$index'), ...all.takeBytes()]);
      put(home, PdfData.pack(data, {'/Type': atom('/ObjStm'), '/N': atom(group.length), '/First': atom(index.length)}));
    }
    final self = ++last, start = offsets[self] = out.length;
    // For each number: free, at a place in the file, or in a stream.
    final places = BytesBuilder();
    for (var i = 0; i <= last; i++) {
      final (kind, a, b) = switch ((offsets[i], homes[i])) {
        (final at?, _) => (1, at, 0),
        (_, (final stream, final index)) => (2, stream, index),
        _ => (0, 0, i == 0 ? 255 : 0),
      };
      places.add([kind, a >> 24 & 255, a >> 16 & 255, a >> 8 & 255, a & 255, b]);
    }
    final index = PdfData.pack(places.takeBytes(), {
      ...trailer,
      '/Type': atom('/XRef'),
      '/Size': atom(last + 1),
      '/W': [atom(1), atom(4), atom(1)],
    });
    final head = BytesBuilder();
    _put(head, {...index.dict, '/Length': atom(index.bytes.length)}, null);
    out
      ..add(ascii.encode('$self 0 obj\r\n'))
      ..add(head.takeBytes())
      ..add(ascii.encode('stream\r\n'))
      ..add(index.bytes)
      ..add(ascii.encode('\r\nendstream\r\nendobj\r\nstartxref\r\n$start\r\n%%EOF\r\n'));
  }

  static void _put(BytesBuilder out, Object value, Uint8List Function(Uint8List)? seal) {
    switch (value) {
      case final Map<String, Object> m:
        out.add(const [0x3C, 0x3C]);
        m.forEach((key, v) {
          out
            ..add(latin1.encode(key))
            ..addByte(0x20);
          _put(out, v, seal);
        });
        out.add(const [0x3E, 0x3E]);
      case final List<Object> l:
        out.addByte(0x5B);
        for (final v in l) {
          _put(out, v, seal);
          out.addByte(0x20);
        }
        out.addByte(0x5D);
      case PdfText(:final bytes):
        final hex = (seal == null ? bytes : seal(bytes)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
        out.add(ascii.encode('<$hex>'));
      case PdfRef(:final number):
        out.add(ascii.encode('$number 0 R'));
      default:
        out.add(latin1.encode('$value'));
    }
  }
}

List<int> _ascii85(List<int> data) {
  final out = <int>[], group = <int>[];
  void flush(int missing) {
    final v = group.fold(0, (v, d) => v * 85 + d);
    out.addAll([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255].take(4 - missing));
    group.clear();
  }

  for (final c in data) {
    if (c == 0x7E) break;
    if (c == 0x7A) out.addAll(const [0, 0, 0, 0]);
    if (c < 0x21 || c > 0x75) continue;
    group.add(c - 0x21);
    if (group.length == 5) flush(0);
  }
  if (group.isNotEmpty) {
    final missing = 5 - group.length;
    group.addAll(List.filled(missing, 84));
    flush(missing);
  }
  return out;
}

/// Reads the instructions that draw a page. Throws if they can't be followed.
List<PdfOp> readOps(Uint8List code) => _Parser(Uint8List(code.length + 4)..setAll(0, code)).ops(code.length);

class _Parser {
  _Parser(this.b);
  final Uint8List b;
  final _offsets = <int, int>{};
  int i = 0;

  static const _odd = EngineException('This document could not be processed. No changes were made.');

  PlainPdf read() {
    try {
      final tail = latin1.decode(Uint8List.sublistView(b, max(0, b.length - 2048)));
      i = int.parse(RegExp(r'startxref\s+(\d+)').allMatches(tail).last[1]!);
      final text = latin1.decode(Uint8List.sublistView(b, i)), end = text.indexOf('trailer');
      if (!text.startsWith('xref') || end < 0) throw _odd;
      int? next;
      for (final line in const LineSplitter().convert(text.substring(4, end))) {
        final parts = line.trim().split(' ');
        if (parts.length == 2) next = int.parse(parts[0]);
        if (parts.length != 3 || next == null) continue;
        if (parts[2] == 'n') _offsets[next] = int.parse(parts[0]);
        next++;
      }
      i += end + 7;
      final trailer = (_value()! as Map<String, Object>)
        ..remove('/Size')
        ..remove('/Prev');
      final objects = <int, Object>{};
      for (final MapEntry(key: number, value: at) in _offsets.entries) {
        final value = _object(at);
        if (value != null) objects[number] = value;
      }
      return PlainPdf._(Uint8List.sublistView(b, 0, _offsets.values.reduce(min)), objects, trailer);
    } on EngineException {
      rethrow;
    } catch (_) {
      // Any slip while reading means the file isn't the regular kind we count on.
      throw _odd;
    }
  }

  List<PdfOp> ops(int end) {
    final all = <PdfOp>[];
    try {
      var args = <Object>[];
      int? start;
      while (true) {
        _space();
        if (i >= end) return all;
        if (b[i] == 0x25) {
          while (i < end && b[i] != 10 && b[i] != 13) {
            i++;
          }
          continue;
        }
        start ??= i;
        final c = b[i];
        if ('/(<[+-.'.codeUnits.contains(c) || c >= 0x30 && c <= 0x39) {
          args.add(_value() ?? const PdfAtom('null'));
          continue;
        }
        final word = _word();
        if (const {'true', 'false', 'null'}.contains(word)) {
          args.add(PdfAtom(word));
          continue;
        }
        if (word == 'BI') _skipInlineImage(end);
        all.add(PdfOp(word, args, start, i));
        args = [];
        start = null;
      }
    } on EngineException {
      rethrow;
    } catch (_) {
      throw _odd;
    }
  }

  void _skipInlineImage(int end) {
    for (_space(); b[i] == 0x2F; _space()) {
      _word();
      _value();
    }
    if (_word() != 'ID') throw _odd;
    // The pixels follow raw. They end at an EI that stands alone and has readable instructions after it.
    for (i++; i + 2 <= end; i++) {
      if (!_isAt(i, 'EI') || !_isSpace(b[i - 1]) || !_isSpace(b[i + 2])) continue;
      final after = b.sublist(i + 2, min(end, i + 12));
      if (after.every((c) => _isSpace(c) && c != 0 || c >= 0x20 && c < 0x7F)) {
        i += 2;
        return;
      }
    }
    throw _odd;
  }

  Object? _object(int at) {
    i = at;
    for (final word in const [null, null, 'obj']) {
      final found = _word();
      if (word != null && found != word) throw _odd;
    }
    final value = _value();
    if (value is! Map<String, Object>) return value;
    _space();
    if (!_isAt(i, 'stream')) return value;
    i += 6;
    if (b[i] == 13) i++;
    if (b[i] == 10) i++;
    final start = i;
    var length = value.remove('/Length');
    if (length is PdfRef) length = _object(_offsets[length.number]!);
    final end = start + int.parse('$length');
    // Make sure we understood the length before trusting that much of the file.
    i = end;
    _space();
    if (!_isAt(i, 'endstream')) throw _odd;
    return PdfData(value, Uint8List.sublistView(b, start, end));
  }

  static bool _isSpace(int c) => c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;
  static final _marks = '()<>[]{}/%'.codeUnits.toSet();

  void _space() {
    while (i < b.length && _isSpace(b[i])) {
      i++;
    }
  }

  bool _isAt(int at, String word) {
    if (at + word.length > b.length) return false;
    for (var k = 0; k < word.length; k++) {
      if (b[at + k] != word.codeUnitAt(k)) return false;
    }
    return true;
  }

  String _word() {
    _space();
    final start = i;
    if (b[i] == 0x2F) i++;
    while (i < b.length && !_isSpace(b[i]) && !_marks.contains(b[i])) {
      i++;
    }
    if (i == start) throw _odd;
    return latin1.decode(Uint8List.sublistView(b, start, i));
  }

  /// Null for the PDF `null`, which means the same as leaving the entry out.
  Object? _value() {
    _space();
    switch (b[i]) {
      case 0x3C when b[i + 1] == 0x3C:
        i += 2;
        final map = <String, Object>{};
        for (_space(); b[i] != 0x3E; _space()) {
          final key = _word();
          // PDFium may leave half a pointer behind, such as "/N 00 R", if it led nowhere.
          if (!key.startsWith('/')) continue;
          final value = _value();
          if (value != null) map[key] = value;
        }
        i += 2;
        return map;
      case 0x5B:
        i++;
        final list = <Object>[];
        for (_space(); b[i] != 0x5D; _space()) {
          list.add(_value() ?? const PdfAtom('null'));
        }
        i++;
        return list;
      case 0x3C:
        return PdfText(_hex());
      case 0x28:
        return PdfText(_literal());
    }
    final word = _word();
    if (word == 'null') return null;
    final number = int.tryParse(word);
    if (number != null && number > 0) {
      // "12 0 R" points at another object.
      final back = i;
      _space();
      if (b[i] == 0x30 && _isSpace(b[i + 1])) {
        i++;
        _space();
        if (b[i] == 0x52 && (_isSpace(b[i + 1]) || _marks.contains(b[i + 1]))) {
          i++;
          return PdfRef(number);
        }
      }
      i = back;
    }
    return PdfAtom(word);
  }

  Uint8List _literal() {
    final out = BytesBuilder();
    var depth = 1;
    for (i++; ; i++) {
      final c = b[i];
      if (c == 0x5C) {
        final e = b[++i];
        if (e >= 0x30 && e <= 0x37) {
          var v = e - 0x30;
          for (var n = 1; n < 3 && b[i + 1] >= 0x30 && b[i + 1] <= 0x37; n++) {
            v = v * 8 + b[++i] - 0x30;
          }
          out.addByte(v & 0xFF);
        } else if (e == 13) {
          if (b[i + 1] == 10) i++;
        } else if (e != 10) {
          out.addByte(switch (e) {
            0x6E => 10,
            0x72 => 13,
            0x74 => 9,
            0x62 => 8,
            0x66 => 12,
            _ => e,
          });
        }
        continue;
      }
      if (c == 0x28) depth++;
      if (c == 0x29 && --depth == 0) {
        i++;
        return out.takeBytes();
      }
      out.addByte(c);
    }
  }

  Uint8List _hex() {
    final digits = <int>[];
    for (i++; b[i] != 0x3E; i++) {
      if (!_isSpace(b[i])) digits.add(int.parse(String.fromCharCode(b[i]), radix: 16));
    }
    i++;
    if (digits.length.isOdd) digits.add(0);
    return Uint8List.fromList([for (var k = 0; k < digits.length; k += 2) digits[k] * 16 + digits[k + 1]]);
  }
}
