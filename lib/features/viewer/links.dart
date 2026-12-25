import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/link.dart';
import 'page_spot.dart';
import 'viewer_model.dart';

/// Whether [link] goes anywhere. The viewer reports every annotation as a link.
bool leads(PdfLink link) => link.url != null || link.dest != null;

/// To another page, or out of the app after asking.
Future<void> followLink(BuildContext context, ViewerModel viewer, PdfLink link) async {
  final url = link.url;
  return url == null ? viewer.moves.follow(link.dest) : openLink(context, url);
}

/// The address that the document links to at [at], in the viewer's coordinates.
Future<Uri?> addressAt(ViewerModel viewer, Offset at) async {
  final spot = PageSpot.under(viewer.pdf, at);
  if (spot == null) return null;
  final point = spot.toPage(at), links = await spot.page.loadLinks();
  return links.firstWhereOrNull((l) => l.url != null && l.rects.any((r) => r.containsPoint(point)))?.url;
}

/// Copies [url] the way people write it: `mailto:` and `tel:` are nothing to paste into a letter.
Future<void> copyLink(BuildContext context, Uri url) async {
  final plain = const {'mailto', 'tel'}.contains(url.scheme) ? Uri.decodeComponent(url.path) : '$url';
  await Clipboard.setData(ClipboardData(text: plain));
  if (context.mounted) say(context, l10n.copiedText(plain));
}
