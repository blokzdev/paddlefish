/// Works out where the words of a scan go when some of them change.
library;

import 'dart:math';

import 'package:collection/collection.dart';

import 'fonts.dart';
import 'markup.dart';
import 'native.dart';
import 'page_code.dart';
import 'page_parts.dart';
import 'scan_sheet.dart';

/// A word of the new text, with where it goes. Exactly one of [old] and [drawn] is set: words that didn't change are moved
/// as they are, so nothing a text reader got wrong ever shows up on the page.
class PlacedWord {
  PlacedWord._(this.text, this.line, {this.old, this.drawn, this.gap, this.isGlued = false, this.breaks = false});
  final String text;
  final ScanWord? old;
  final DrawnWord? drawn;

  /// The line it would like to be on, and how far from the word before it.
  final int line;
  final double? gap;

  /// Whether it is the rest of a word that starts on the line above, and whether a line end was typed before it.
  final bool isGlued, breaks;

  int row = 0;
  double start = 0, end = 0, base = 0;
}

/// Puts [text] where [block] is, with whatever is given changed.
List<PlacedWord> placeWords(
  TextBlock block,
  String text,
  TextLook look,
  FontPaths fonts, {
  double dx = 0,
  double dy = 0,
  double? width,
}) {
  final scan = block.scan!, old = scan.words, isNewLook = look != block.look;
  bool glued(int i) =>
      i > 0 &&
      old[i - 1].line != old[i].line &&
      RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true).hasMatch(old[i - 1].text);
  final halves = {
    for (var i = 1; i < old.length; i++)
      if (glued(i)) old[i - 1].text + old[i].text: old[i - 1].text.length,
  };
  final fresh = <({String text, bool isGlued, bool breaks})>[];
  for (final (n, line) in text.split('\n').indexed) {
    for (final (k, word) in line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).indexed) {
      final cut = isNewLook ? null : halves[word];
      fresh.add((text: word.substring(0, cut), isGlued: false, breaks: n > 0 && k == 0));
      if (cut != null) fresh.add((text: word.substring(cut), isGlued: true, breaks: false));
    }
  }

  // What is written between words, unless there is a better guess.
  final gaps = [
    for (var i = 1; i < old.length; i++)
      if (old[i].line == old[i - 1].line) old[i].start - old[i - 1].end,
  ]..sort();
  final usual = gaps.isEmpty ? 0.27 : gaps[gaps.length ~/ (block.isJustified ? 4 : 2)] / block.look.size;
  final space = usual.clamp(0.15, 0.6) * look.size;
  double? gapBefore(int i) =>
      i > 0 && old[i - 1].line == old[i].line && !isNewLook ? old[i].start - old[i - 1].end : null;

  final kept = isNewLook
      ? List<int?>.filled(fresh.length, null)
      : _matches([for (final w in old) w.text], fresh.map((w) => w.text).toList());
  final words = <PlacedWord>[], changedLines = <int>{};
  var next = 0;
  for (var j = 0; j < fresh.length; j++) {
    final (:text, :isGlued, :breaks) = fresh[j];
    if (kept[j] case final i?) {
      for (; next < i; next++) {
        changedLines.add(old[next].line);
      }
      // The distance only means something if what stood before it still does.
      final isNext = j > 0 && (kept[j - 1] == i - 1 || kept[j - 1] == null);
      words.add(
        PlacedWord._(
          text,
          old[i].line,
          old: old[i],
          gap: isNext ? gapBefore(i) : null,
          isGlued: isGlued,
          breaks: breaks,
        ),
      );
      next = i + 1;
      continue;
    }
    // Up to the next word that is still there, new words take the places of old ones.
    final until = kept.skip(j).nonNulls.firstOrNull ?? old.length, replaces = next < until ? next++ : null;
    final line = replaces == null ? (words.lastOrNull?.line ?? 0) : old[replaces].line;
    changedLines.add(line);
    if (text.runes.any(needsShaping)) {
      throw const EngineException("Paddlefish can't write this script into a page yet. Nothing was changed.");
    }
    final drawn = DrawnWord.of(text, look, fonts);
    if (drawn == null) throw EngineException('No font on this device can write "$text". Nothing was changed.');
    words.add(
      PlacedWord._(
        text,
        line,
        drawn: drawn,
        gap: replaces == null ? null : gapBefore(replaces),
        isGlued: isGlued,
        breaks: breaks,
      ),
    );
  }
  for (; next < old.length; next++) {
    changedLines.add(old[next].line);
  }

  // Lines keep what they have for as long as it fits. A line that changed passes on what doesn't, and takes what now does.
  final lines = groupBy(old, (w) => w.line), last = scan.baselines.length - 1;
  double leftOf(int row) => lines[min(row, last)]!.map((w) => w.start).min;
  double rightOf(int row) => lines[min(row, last)]!.map((w) => w.end).max;
  final low = old.map((w) => w.start).min, high = old.map((w) => w.end).max;
  final room = width ?? (high + block.roomAfter) - (low - block.roomBefore);
  double lengthOf(PlacedWord w) =>
      w.old == null ? (w.drawn!.right - w.drawn!.left) * look.size : w.old!.end - w.old!.start;
  double gapOf(PlacedWord w) => w.isGlued ? 0 : w.gap ?? space;
  final rows = <List<PlacedWord>>[[]];
  var row = 0, isChanged = width != null || changedLines.contains(0), used = 0.0;
  double indent(int row) => block.align == MarkupAlign.left ? leftOf(row) - low : 0;
  for (final w in words) {
    final isFirst = rows.last.isEmpty, needed = used + (isFirst ? 0 : gapOf(w)) + lengthOf(w);
    final fits = needed <= room - indent(row) + space * (block.isJustified ? 0.15 * rows.last.length : 0.3);
    final wants = w.line > row && !(isChanged && fits);
    if (!isFirst && (w.breaks || wants || !fits)) {
      row++;
      rows.add([]);
      // Back in step once a line starts with the word it always did.
      isChanged = width != null || w.old == null || w.old != lines[row]?.first || changedLines.contains(row);
      used = lengthOf(w);
    } else {
      used = needed;
    }
    rows.last.add(w);
    w.row = row;
  }

  final du = dx * scan.ux + dy * scan.uy, dv = dy * scan.ux - dx * scan.uy;
  for (final (n, row) in rows.indexed) {
    if (row.isEmpty) continue;
    var length = lengthOf(row.first) + row.skip(1).map((w) => gapOf(w) + lengthOf(w)).sum, stretch = 0.0;
    final isWhole = row.every((w) => w.old?.line == n) && row.length == lines[n]?.length;
    if (block.isJustified && !isWhole && n + 1 < rows.length && !rows[n + 1].first.breaks && row.length > 1) {
      final spare = (room - indent(n) - length) / (row.length - 1);
      if (spare < space * 1.5) stretch = max(spare, -space * 0.4);
      length += stretch * (row.length - 1);
    }
    final base = n <= last ? scan.baselines[n] : scan.baselines[last] - block.pitch * (n - last);
    var at = switch (block.align) {
      MarkupAlign.left => leftOf(n),
      MarkupAlign.center => (leftOf(n) + rightOf(n) - length) / 2,
      MarkupAlign.right => rightOf(n) - length,
    };
    for (final (i, w) in row.indexed) {
      if (i > 0) at += gapOf(w) + stretch;
      w
        ..start = at + du
        ..end = (at += lengthOf(w)) + du
        ..base = base + dv;
    }
  }
  return words;
}

/// For each of [now], which of [was] it is. As many as possible, in order.
List<int?> _matches(List<String> was, List<String> now) {
  final out = List<int?>.filled(now.length, null);
  var head = 0, tail = 0;
  while (head < was.length && head < now.length && was[head] == now[head]) {
    out[head] = head++;
  }
  while (tail < was.length - head &&
      tail < now.length - head &&
      was[was.length - 1 - tail] == now[now.length - 1 - tail]) {
    tail++;
    out[now.length - tail] = was.length - tail;
  }
  final n = was.length - tail - head, m = now.length - tail - head;
  final best = List.generate(n + 1, (_) => List.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      best[i][j] = was[head + i] == now[head + j] ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1]);
    }
  }
  for (var i = 0, j = 0; i < n && j < m;) {
    if (was[head + i] == now[head + j]) {
      out[head + j++] = head + i++;
    } else if (best[i + 1][j] >= best[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return out;
}
