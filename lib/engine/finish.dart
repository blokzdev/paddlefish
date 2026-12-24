/// The last pass over a file that PDFium saved, before it leaves the app: packing it, and locking it with a password.
///
/// PDFium writes every small thing out in full, so a file that came tightly packed could end up several times as large.
/// It can also open locked files, but not make them. We use AES-256 as set out in PDF 2.0 (security handler revision 6):
/// encrypt every string and stream, then write a new index.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:pointycastle/export.dart'
    show AESEngine, CBCBlockCipher, ECBBlockCipher, KeyParameter, ParametersWithIV;

import 'native.dart';
import 'plain_pdf.dart';
import 'tidy.dart';

/// Files larger than this are mostly pictures. Packing the rest wouldn't be worth the wait, nor the memory.
const _tooLarge = 100 << 20;

/// Whether the PDF at [path] has its small parts packed together.
bool isTight(String path) {
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    file.setPositionSync(max(0, length - 2048));
    final last = RegExp(r'startxref\s+(\d+)').allMatches(latin1.decode(file.readSync(2048))).lastOrNull;
    final at = int.parse(last?[1] ?? '0');
    if (at <= 0 || at >= length) return false;
    file.setPositionSync(at);
    return RegExp(r'^\s*\d+\s+\d+\s+obj').hasMatch(latin1.decode(file.readSync(40)));
  } finally {
    file.closeSync();
  }
}

/// Whether the PDF at [path], which PDFium saved, may hold more than its own form. See [keepOneForm].
Future<bool> hasSecondForm(String path) => Isolate.run(() {
  final file = File(path).openSync();
  try {
    if (file.lengthSync() > _tooLarge) return false;
    var last = '';
    while (true) {
      final next = latin1.decode(file.readSync(1 << 20)), here = last + next;
      if (next.isEmpty) return false;
      if (here.contains('/XFA') || here.contains('/UR3')) return true;
      last = next.substring(max(0, next.length - 4));
    }
  } finally {
    file.closeSync();
  }
});

/// Makes the PDF at [path], which PDFium saved without a password, ready to leave: [tight] packs it, [oneForm] takes out a
/// second one, and [password] locks it. A file that can't be packed stays as it is. One that can't be locked is an error.
Future<void> finishPdf(String path, {String? password, bool tight = false, bool oneForm = false}) async {
  final file = File(path), mayPack = tight && await file.length() <= _tooLarge;
  if (password == null && !mayPack && !oneForm) return;
  final made = '$path.part';
  try {
    await Isolate.run(() {
      final pdf = PlainPdf.parse(File(path).readAsBytesSync());
      if (pdf.trailer.containsKey('/Encrypt')) throw const EngineException('This document is locked already.');
      if (oneForm) {
        keepOneForm(pdf);
        pdf.dropUnused();
      }
      final bytes = password == null ? pdf.write(tight: mayPack) : _lock(pdf, password, tight: mayPack);
      File(made).writeAsBytesSync(bytes, flush: true);
    });
    await onEngine(_compare, (path, made, password));
    await File(made).rename(path);
  } catch (e) {
    if (File(made).existsSync()) await File(made).delete();
    if (password != null) rethrow;
    debugPrint('Left as it was: $e');
  }
}

/// Makes sure that [made] opens and has the pages of [path], as it is about to take its place.
void _compare((String path, String made, String? password) m) {
  final (path, made, password) = m;
  final before = withFile(path, pdf.FPDF_GetPageCount),
      after = withFile(made, password: password, pdf.FPDF_GetPageCount);
  if (before != after) throw const EngineException('This document could not be processed. Nothing was changed.');
}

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

Uint8List _lock(PlainPdf pdf, String password, {required bool tight}) {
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

  final id = PdfText(_randomBytes(16));
  Object atom(String text) => PdfAtom(text);
  final lock = pdf.add({
    '/Filter': atom('/Standard'),
    '/V': atom('5'),
    '/R': atom('6'),
    '/Length': atom('256'),
    '/P': atom('-4'),
    '/CF': {
      '/StdCF': {'/AuthEvent': atom('/DocOpen'), '/CFM': atom('/AESV3'), '/Length': atom('32')},
    },
    '/StmF': atom('/StdCF'),
    '/StrF': atom('/StdCF'),
    '/U': PdfText(Uint8List.fromList(u)),
    '/UE': PdfText(ue),
    '/O': PdfText(Uint8List.fromList(o)),
    '/OE': PdfText(oe),
    '/Perms': PdfText(sealedPerms),
  });
  pdf.trailer['/Encrypt'] = lock;
  pdf.trailer['/ID'] = [id, id];
  return pdf.write(seal: (data) => _seal(fileKey, data), open: lock.number, tight: tight);
}
