/// Locks a finished PDF with a password, using AES-256 as set out in PDF 2.0 (security handler revision 6).
///
/// PDFium can open locked files but not make them. It always saves a plain, regular file, one object after another with
/// a simple index, so locking is a last pass over that file: encrypt every string and stream, then write a new index.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart'
    show AESEngine, CBCBlockCipher, ECBBlockCipher, KeyParameter, ParametersWithIV;

import 'native.dart' show EngineException;

/// Replaces the unlocked PDF at [path] with one that needs [password] to open.
Future<void> lockPdf(String path, String password) => Isolate.run(() {
  final locked = lockBytes(File(path).readAsBytesSync(), password);
  File(path).writeAsBytesSync(locked, flush: true);
});

final _random = Random.secure();
Uint8List _randomBytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _random.nextInt(256)]);

Uint8List _cbc(Uint8List key, Uint8List iv, Uint8List data) {
  final aes = CBCBlockCipher(AESEngine())..init(true, ParametersWithIV(KeyParameter(key), iv));
  final out = Uint8List(data.length);
  for (var i = 0; i < data.length; i += 16) {
    aes.processBlock(data, i, out, i);
  }
  return out;
}

/// A random start, then the data padded to whole blocks and encrypted.
Uint8List _seal(Uint8List key, Uint8List data) {
  final iv = _randomBytes(16), pad = 16 - data.length % 16;
  final padded = Uint8List(data.length + pad)
    ..setAll(0, data)
    ..fillRange(data.length, data.length + pad, pad);
  return Uint8List.fromList([...iv, ..._cbc(key, iv, padded)]);
}

/// Turns a password into a key, slowly on purpose (algorithm 2.B).
Uint8List _harden(List<int> password, List<int> salt, [List<int> user = const []]) {
  var k = sha256.convert([...password, ...salt, ...user]).bytes;
  for (var round = 0, last = 0; round < 64 || last > round - 32; round++) {
    final one = [...password, ...k, ...user];
    final many = Uint8List(one.length * 64);
    for (var i = 0; i < 64; i++) {
      many.setAll(i * one.length, one);
    }
    final e = _cbc(Uint8List.fromList(k.sublist(0, 16)), Uint8List.fromList(k.sublist(16, 32)), many);
    final hash = switch (e.take(16).fold(0, (a, b) => a + b) % 3) {
      0 => sha256,
      1 => sha384,
      _ => sha512,
    };
    k = hash.convert(e).bytes;
    last = e.last;
  }
  return Uint8List.fromList(k.sublist(0, 32));
}

String _hex(List<int> bytes) => '<${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}>';

Uint8List lockBytes(Uint8List plain, String password) {
  final secret = utf8.encode(password).take(127).toList(), owner = _randomBytes(32);
  final fileKey = _randomBytes(32), noIv = Uint8List(16);

  // Two ways to unwrap the file's key: the reader's password, and an owner's nobody knows, since we don't use one.
  final uSalts = _randomBytes(16);
  final u = [..._harden(secret, uSalts.sublist(0, 8)), ...uSalts];
  final ue = _cbc(_harden(secret, uSalts.sublist(8)), noIv, fileKey);
  final oSalts = _randomBytes(16);
  final o = [..._harden(owner, oSalts.sublist(0, 8), u), ...oSalts];
  final oe = _cbc(_harden(owner, oSalts.sublist(8), u), noIv, fileKey);
  const allowed = 0xFFFFFFFC; // Whoever can open it may do anything with it.
  final perms = Uint8List(16)
    ..buffer.asByteData().setUint32(0, allowed, Endian.little)
    ..setAll(4, [0xFF, 0xFF, 0xFF, 0xFF, 0x54, 0x61, 0x64, 0x62]) // "T" for true, then "adb".
    ..setAll(12, _randomBytes(4));
  final sealedPerms = Uint8List(16);
  (ECBBlockCipher(AESEngine())..init(true, KeyParameter(fileKey))).processBlock(perms, 0, sealedPerms, 0);

  final pdf = _Reader(plain), out = BytesBuilder(copy: false), offsets = <int, int>{};
  out.add(Uint8List.sublistView(plain, 0, pdf.firstObject));
  pdf.eachObject((number, start, end) {
    offsets[number] = out.length;
    out.add(ascii.encode('$number 0 obj\r\n'));
    pdf.rewrite(start, end, out, (data) => _seal(fileKey, data));
    out.add(ascii.encode('\r\nendobj\r\n'));
  });

  final last = offsets.keys.fold(0, max) + 1;
  offsets[last] = out.length;
  out.add(
    ascii.encode(
      '$last 0 obj\r\n<</Filter/Standard/V 5/R 6/Length 256/P -4/EncryptMetadata true'
      '/CF<</StdCF<</AuthEvent/DocOpen/CFM/AESV3/Length 32>>>>/StmF/StdCF/StrF/StdCF'
      '/U${_hex(u)}/UE${_hex(ue)}/O${_hex(o)}/OE${_hex(oe)}/Perms${_hex(sealedPerms)}>>\r\nendobj\r\n',
    ),
  );
  final index = out.length;
  final table = StringBuffer('xref\r\n0 ${last + 1}\r\n0000000000 65535 f\r\n');
  for (var i = 1; i <= last; i++) {
    final at = offsets[i];
    table.write(at == null ? '0000000000 65535 f\r\n' : '${'$at'.padLeft(10, '0')} 00000 n\r\n');
  }
  final id = _hex(_randomBytes(16));
  table
    ..write('trailer\r\n<<${pdf.trailerEntries}/Size ${last + 1}/Encrypt $last 0 R/ID[$id$id]>>\r\n')
    ..write('startxref\r\n$index\r\n%%EOF\r\n');
  out.add(latin1.encode(table.toString()));
  return out.takeBytes();
}

/// Reads just enough PDF to find objects, and the strings and streams inside them.
class _Reader {
  _Reader(this.b) {
    final tail = latin1.decode(Uint8List.sublistView(b, max(0, b.length - 2048)));
    final at = RegExp(r'startxref\s+(\d+)').allMatches(tail).lastOrNull;
    if (at == null) throw _odd;
    _readIndex(int.parse(at[1]!));
  }

  static const _odd = EngineException('This document could not be locked with a password.');

  final Uint8List b;
  final _objects = <(int, int)>[]; // (number, offset)
  late final int _indexAt;
  late final String trailerEntries;

  int get firstObject => _objects.first.$2;

  void _readIndex(int at) {
    _indexAt = at;
    final text = latin1.decode(Uint8List.sublistView(b, at));
    if (!text.startsWith('xref')) throw _odd;
    final end = text.indexOf('trailer');
    if (end < 0) throw _odd;
    int? next;
    for (final line in const LineSplitter().convert(text.substring(4, end))) {
      final parts = line.trim().split(' ');
      if (parts.length == 2) next = int.parse(parts[0]);
      if (parts.length != 3 || next == null) continue;
      if (parts[2] == 'n') _objects.add((next, int.parse(parts[0])));
      next++;
    }
    if (_objects.isEmpty) throw _odd;
    _objects.sort((x, y) => x.$2.compareTo(y.$2));
    final trailer = text.substring(end);
    String keep(String key) => RegExp('/$key\\s+\\d+\\s+\\d+\\s+R').firstMatch(trailer)?[0] ?? '';
    trailerEntries = '${keep('Root')}${keep('Info')}';
    if (trailerEntries.isEmpty) throw _odd;
  }

  /// Visits each object's number and the span of its contents, between `obj` and `endobj`.
  void eachObject(void Function(int number, int start, int end) visit) {
    for (final (i, (number, offset)) in _objects.indexed) {
      final start = _after(offset, 'obj');
      var end = i + 1 < _objects.length ? _objects[i + 1].$2 : _indexAt;
      final word = ascii.encode('endobj');
      while (end > start && !_isAt(end, word)) {
        end--;
      }
      if (end <= start) throw _odd;
      visit(number, start, end);
    }
  }

  int _after(int from, String word) {
    final w = ascii.encode(word);
    for (var i = from; i < from + 40 && i < b.length; i++) {
      if (_isAt(i, w)) return i + w.length;
    }
    throw _odd;
  }

  bool _isAt(int i, List<int> word) {
    if (i < 0 || i + word.length > b.length) return false;
    for (var k = 0; k < word.length; k++) {
      if (b[i + k] != word[k]) return false;
    }
    return true;
  }

  static bool _isSpace(int c) => c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;
  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  /// Copies an object to [out] with its strings and stream passed through [seal].
  void rewrite(int start, int end, BytesBuilder out, Uint8List Function(Uint8List) seal) {
    final body = BytesBuilder();
    var i = start, depth = 0;
    int? lengthAt, lengthValue; // Where the stream's own /Length goes in [body], and what it says.
    while (i < end) {
      final c = b[i];
      if (c == 0x28) {
        final (text, next) = _literal(i);
        body.add(ascii.encode(_hex(seal(text))));
        i = next;
      } else if (c == 0x3C && b[i + 1] != 0x3C) {
        final (text, next) = _hexString(i);
        body.add(ascii.encode(_hex(seal(text))));
        i = next;
      } else if (c == 0x3C || (c == 0x3E && b[i + 1] == 0x3E)) {
        depth += c == 0x3C ? 1 : -1;
        body.add([c, c]);
        i += 2;
      } else if (c == 0x2F) {
        var j = i + 1;
        while (j < end && !_isSpace(b[j]) && !'()<>[]{}/%'.codeUnits.contains(b[j])) {
          j++;
        }
        final name = latin1.decode(Uint8List.sublistView(b, i, j));
        if (name == '/Length' && depth == 1) {
          while (_isSpace(b[j])) {
            j++;
          }
          var value = 0;
          while (_isDigit(b[j])) {
            value = value * 10 + b[j++] - 0x30;
          }
          lengthAt = body.length;
          lengthValue = value;
        } else {
          body.add(Uint8List.sublistView(b, i, j));
        }
        i = j;
      } else if (c == 0x73 && depth == 0 && lengthAt != null && _isAt(i, ascii.encode('stream'))) {
        i += 6;
        if (b[i] == 13) i++;
        if (b[i] == 10) i++;
        final after = i + lengthValue!;
        // Make sure we understood the length before encrypting that much.
        if (after > end || !latin1.decode(Uint8List.sublistView(b, after, end)).trimLeft().startsWith('endstream')) {
          throw _odd;
        }
        final data = seal(Uint8List.sublistView(b, i, after));
        final head = body.takeBytes();
        out
          ..add(Uint8List.sublistView(head, 0, lengthAt))
          ..add(ascii.encode('/Length ${data.length} '))
          ..add(Uint8List.sublistView(head, lengthAt))
          ..add(ascii.encode('stream\r\n'))
          ..add(data)
          ..add(ascii.encode('\r\nendstream'));
        return;
      } else {
        body.addByte(c);
        i++;
      }
    }
    if (lengthAt != null) {
      // An ordinary dictionary that happens to have a /Length.
      final head = body.takeBytes();
      out
        ..add(Uint8List.sublistView(head, 0, lengthAt))
        ..add(ascii.encode('/Length $lengthValue '))
        ..add(Uint8List.sublistView(head, lengthAt));
    } else {
      out.add(body.takeBytes());
    }
  }

  (Uint8List, int) _literal(int i) {
    final out = BytesBuilder();
    var depth = 1;
    for (i++; i < b.length; i++) {
      final c = b[i];
      if (c == 0x5C) {
        final e = b[++i];
        if (e >= 0x30 && e <= 0x37) {
          var v = e - 0x30, n = 1;
          while (n < 3 && b[i + 1] >= 0x30 && b[i + 1] <= 0x37) {
            v = v * 8 + b[++i] - 0x30;
            n++;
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
      if (c == 0x29 && --depth == 0) return (out.takeBytes(), i + 1);
      out.addByte(c);
    }
    throw _odd;
  }

  (Uint8List, int) _hexString(int i) {
    final digits = <int>[];
    for (i++; b[i] != 0x3E; i++) {
      if (_isSpace(b[i])) continue;
      final v = int.tryParse(String.fromCharCode(b[i]), radix: 16);
      if (v == null) throw _odd;
      digits.add(v);
    }
    if (digits.length.isOdd) digits.add(0);
    return (Uint8List.fromList([for (var k = 0; k < digits.length; k += 2) digits[k] * 16 + digits[k + 1]]), i + 1);
  }
}
