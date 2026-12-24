import 'package:flutter/foundation.dart';

import '../../core/services.dart';
import '../document/session.dart';
import 'scan_reader.dart';

/// Reads scanned pages when their words are needed, such as to change one or to mark it for redaction. Those that were
/// read by a scanner may need some help: a few leave the words beside where they are seen.
///
/// Nothing on the page looks different afterwards. So this isn't a step to undo, nor something to save by itself.
class PageReader extends ChangeNotifier {
  PageReader(this._services, this.session);
  final Services _services;
  final DocumentSession session;
  bool _disposed = false;

  final _reading = <int, Future<bool>>{};

  /// Scans in which no words could be made out, and how the document was arranged by then.
  final _blank = <int>{};

  int _arrangement = -1;

  /// Pages whose words are where they can be seen, as of a revision.
  final _settled = <int>{};
  int _revision = -1;

  /// Pages whose words can't be put there.
  final _hopeless = <int>{};

  bool isReading(int page) => _reading.containsKey(page);

  /// Whether [page] is a scan in which no words could be made out.
  bool isBlank(int page) => _blank.contains(page) && _arrangement == session.arrangement;

  /// Remembers that no words could be made out on [pages], so that nobody is asked to read them again.
  void leaveBlank(Iterable<int> pages) {
    _notice();
    _blank.addAll(pages);
  }

  /// Makes sure that the words on [page] can be used if it is a scan. True if there are any that weren't there before.
  Future<bool> read(int page) async {
    _notice();
    if (_blank.contains(page) || _disposed) return false;
    return _reading[page] ??= _read(page);
  }

  /// Forgets what may have changed since.
  void _notice() {
    if (_revision != session.revision) _settled.clear();
    _revision = session.revision;
    if (_arrangement == session.arrangement) return;
    _arrangement = session.arrangement;
    _blank.clear();
    _hopeless.clear();
  }

  Future<void> _last = Future.value();

  /// Makes sure that the words behind scanned [pages] lie where the reader sees them. True if some didn't.
  Future<bool> settle(Iterable<int> pages) {
    final done = _last.then((_) => _settle(pages));
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<bool> _settle(Iterable<int> pages) async {
    _notice();
    Future<List<int>> beside(Iterable<int> pages) async => [
      for (final n in pages)
        if (!_disposed && n <= session.pageCount && await _services.engine.hasSlipped(session.document, n)) n,
    ];
    final some = pages.where((n) => !_settled.contains(n) && !_hopeless.contains(n)).toList();
    final slipped = await beside(some);
    _settled.addAll(some);
    if (slipped.isEmpty) return false;
    try {
      int? words;
      while (words == null) {
        if (_disposed || _arrangement != session.arrangement) return false;
        words = await session.settle(slipped, at: session.revision);
      }
      _hopeless.addAll(await beside(slipped));
      return words > 0;
    } catch (_) {
      _hopeless.addAll(slipped);
      rethrow;
    }
  }

  Future<bool> _read(int page) async {
    try {
      while (!_disposed && page <= session.pageCount) {
        final revision = session.revision, arrangement = session.arrangement, document = session.document;
        if (!await _services.engine.looksScanned(document, page) || _disposed) return await settle([page]);
        notifyListeners();
        final reading = await readScan(_services, document, page);
        if (_disposed) break;
        final words = reading.words.isEmpty ? 0 : await session.learn(reading, at: revision);
        if (arrangement != session.arrangement) return false; // It may be another page by now.
        if (words == null) continue; // What was read may not be there any more.
        if (words == 0) _blank.add(page);
        return words > 0;
      }
      return false;
    } catch (_) {
      _blank.add(page);
      rethrow;
    } finally {
      _reading.remove(page)?.ignore();
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
