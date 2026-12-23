import 'package:flutter/foundation.dart';

import '../../core/services.dart';
import '../document/session.dart';
import 'scan_reader.dart';

/// Reads scanned pages when their words are needed, such as to change one or to mark it for redaction.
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

  bool isReading(int page) => _reading.containsKey(page);

  /// Whether [page] is a scan in which no words could be made out.
  bool isBlank(int page) => _blank.contains(page) && _arrangement == session.arrangement;

  /// Makes sure that the words on [page] can be used if it is a scan. True if there are any that weren't there before.
  Future<bool> read(int page) async {
    if (_arrangement != session.arrangement) {
      _arrangement = session.arrangement;
      _blank.clear();
    }
    if (_blank.contains(page) || _disposed) return false;
    return _reading[page] ??= _read(page);
  }

  Future<bool> _read(int page) async {
    try {
      while (!_disposed && page <= session.pageCount) {
        final revision = session.revision, arrangement = session.arrangement, document = session.document;
        if (!await _services.engine.looksScanned(document, page) || _disposed) break;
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
