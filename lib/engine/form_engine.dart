/// Reads and fills interactive form fields (AcroForms).
library;

import 'dart:ffi';
import 'dart:math';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'form_labels.dart';
import 'form_rules.dart';
import 'native.dart';

enum FieldType { text, checkbox, radio, dropdown, list, button, signature }

class PdfField {
  const PdfField({
    required this.page,
    required this.index,
    required this.name,
    required this.label,
    required this.type,
    required this.rect,
    required this.value,
    required this.checked,
    required this.options,
    required this.selected,
    required this.readOnly,
    required this.required,
    required this.multiline,
    required this.password,
    required this.fontSize,
    this.maxLength,
    this.rules = const FieldRules(),
  });

  final int page;

  /// Position in the page's annotation list. Only valid until marks are added or removed; use [name] to compare.
  final int index;
  final String name;
  final String label;
  final FieldType type;
  final PdfRect rect;
  final String value;
  final bool checked;
  final List<String> options;
  final Set<int> selected;
  final bool readOnly, required, multiline, password;
  final double fontSize;

  /// The most letters that fit, if the form's author set a limit.
  final int? maxLength;
  final FieldRules rules;

  bool get isFillable => !readOnly && type != FieldType.button;
  bool get isEmpty => switch (type) {
    FieldType.text || FieldType.dropdown => value.isEmpty,
    FieldType.checkbox || FieldType.radio => !checked,
    FieldType.list => selected.isEmpty,
    FieldType.button || FieldType.signature => false,
  };
}

/// What to put in a field. Exactly one of these applies, depending on the field's type.
class FieldChange {
  const FieldChange.text(this.text) : checked = null, option = null;
  const FieldChange.checked(this.checked) : text = null, option = null;
  const FieldChange.option(this.option, {bool this.checked = true}) : text = null;
  final String? text;
  final bool? checked;
  final int? option;
}

/// One field and what to put in it.
typedef FieldFill = (PdfField, FieldChange);

R _withForm<R>(FPDF_DOCUMENT doc, R Function(FPDF_FORMHANDLE form) body) => using((a) {
  final info = a<FPDF_FORMFILLINFO>();
  info.ref.version = 1;
  final form = pdf.FPDFDOC_InitFormFillEnvironment(doc, info);
  if (form == nullptr) throw const EngineException("This form can't be filled in.");
  try {
    return body(form);
  } finally {
    pdf.FPDFDOC_ExitFormFillEnvironment(form);
  }
});

R _withFormPage<R>(FPDF_DOCUMENT doc, FPDF_FORMHANDLE form, int number, R Function(FPDF_PAGE page) body) =>
    withPage(doc, number, (page) {
      pdf.FORM_OnAfterLoadPage(page, form);
      try {
        return body(page);
      } finally {
        pdf.FORM_OnBeforeClosePage(page, form);
      }
    });

/// Every field in the document, or on some [pages] of it, in the order the form's author laid them out.
List<PdfField> readFields(FPDF_DOCUMENT doc, {Set<int>? pages}) {
  if (pdf.FPDF_GetFormType(doc) == 0) return const [];
  return _withForm(doc, (form) {
    final fields = <PdfField>[];
    for (var number = 1; number <= pdf.FPDF_GetPageCount(doc); number++) {
      if (pages?.contains(number) == false) continue;
      _withFormPage(doc, form, number, (page) {
        final origin = PageOrigin.of(page), here = <PdfField>[], words = PrintedLabels(page);
        for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
          final annot = pdf.FPDFPage_GetAnnot(page, i);
          if (annot == nullptr) continue;
          final field = pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET
              ? _readField(form, annot, number, i, origin, words)
              : null;
          if (field != null) here.add(field);
          pdf.FPDFPage_CloseAnnot(annot);
        }
        fields.addAll(readingOrder(here));
      });
    }
    return fields;
  });
}

/// The author's order, except where two fields on one line were laid out back to front.
List<PdfField> readingOrder(List<PdfField> fields) {
  bool sameLine(PdfRect a, PdfRect b) =>
      min(a.top, b.top) - max(a.bottom, b.bottom) > min(a.top - a.bottom, b.top - b.bottom) / 2;
  bool swapped(PdfField a, PdfField b) => sameLine(a.rect, b.rect) && b.rect.right <= a.rect.left + 1;

  final sorted = [...fields];
  final back = [for (var i = 1; i < sorted.length; i++) swapped(sorted[i - 1], sorted[i])].where((b) => b).length;
  final on = [for (var i = 1; i < sorted.length; i++) swapped(sorted[i], sorted[i - 1])].where((b) => b).length;
  // Mostly right to left is how some languages are read.
  if (back > on) return sorted;
  for (var i = 1; i < sorted.length; i++) {
    for (var j = i; j > 0 && swapped(sorted[j - 1], sorted[j]); j--) {
      final moved = sorted[j];
      sorted[j] = sorted[j - 1];
      sorted[j - 1] = moved;
    }
  }
  return sorted;
}

PdfField? _readField(
  FPDF_FORMHANDLE form,
  FPDF_ANNOTATION annot,
  int page,
  int index,
  PageOrigin origin,
  PrintedLabels words,
) => using((a) {
  final type = switch (pdf.FPDFAnnot_GetFormFieldType(form, annot)) {
    FPDF_FORMFIELD_TEXTFIELD => FieldType.text,
    FPDF_FORMFIELD_CHECKBOX => FieldType.checkbox,
    FPDF_FORMFIELD_RADIOBUTTON => FieldType.radio,
    FPDF_FORMFIELD_COMBOBOX => FieldType.dropdown,
    FPDF_FORMFIELD_LISTBOX => FieldType.list,
    FPDF_FORMFIELD_PUSHBUTTON => FieldType.button,
    FPDF_FORMFIELD_SIGNATURE => FieldType.signature,
    _ => null,
  };
  if (type == null) return null;
  if (pdf.FPDFAnnot_GetFlags(annot) & (FPDF_ANNOT_FLAG_HIDDEN | FPDF_ANNOT_FLAG_NOVIEW) != 0) return null;
  final flags = pdf.FPDFAnnot_GetFormFieldFlags(form, annot);
  final r = a<FS_RECTF>();
  pdf.FPDFAnnot_GetRect(annot, r);
  if (r.ref.right - r.ref.left < 1 || r.ref.top - r.ref.bottom < 1) return null;
  final name = readWide((b, n) => pdf.FPDFAnnot_GetFormFieldName(form, annot, b, n));
  final label = readWide((b, n) => pdf.FPDFAnnot_GetFormFieldAlternateName(form, annot, b, n));
  final options = [
    for (var o = 0; o < pdf.FPDFAnnot_GetOptionCount(form, annot); o++)
      readWide((b, n) => pdf.FPDFAnnot_GetOptionLabel(form, annot, o, b, n)),
  ];
  final size = a<Float>(), most = a<Float>();
  pdf.FPDFAnnot_GetFontSize(form, annot, size);
  final limited = type == FieldType.text && pdf.FPDFAnnot_GetNumberValue(annot, a.bytes('MaxLen'), most) != 0;
  String script(int event) => type != FieldType.text
      ? ''
      : readWide((b, n) => pdf.FPDFAnnot_GetFormAdditionalActionJavaScript(form, annot, event, b, n));
  // "Date Format: MM/DD/YYYY" tells how, not what.
  final box = PdfRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom);
  final isNamed =
      label.isNotEmpty &&
      label != name.split('.').last.replaceAll(RegExp(r'\[\d+\]'), '') &&
      !label.contains(RegExp(r'\bformat\b', caseSensitive: false));
  final shown = isNamed
      ? PrintedLabels.brief(label)
      : words.near(box, isTick: type == .checkbox || type == .radio) ?? _humanize(name);
  return PdfField(
    page: page,
    index: index,
    name: name,
    label: shown,
    type: type,
    rect: origin.toPage(box),
    value: readWide((b, n) => pdf.FPDFAnnot_GetFormFieldValue(form, annot, b, n)),
    checked: pdf.FPDFAnnot_IsChecked(form, annot) != 0,
    options: options,
    selected: {
      for (var o = 0; o < options.length; o++)
        if (pdf.FPDFAnnot_IsOptionSelected(form, annot, o) != 0) o,
    },
    readOnly: flags & FPDF_FORMFLAG_READONLY != 0,
    required: flags & FPDF_FORMFLAG_REQUIRED != 0,
    multiline: type == FieldType.text && flags & FPDF_FORMFLAG_TEXT_MULTILINE != 0,
    password: type == FieldType.text && flags & FPDF_FORMFLAG_TEXT_PASSWORD != 0,
    fontSize: size.value,
    maxLength: limited && most.value >= 1 ? most.value.round() : null,
    rules: type != FieldType.text
        ? const FieldRules()
        : FieldRules.of(
            isNamed ? label : '$shown\n$label',
            keystroke: script(FPDF_ANNOT_AACTION_KEY_STROKE),
            format: script(FPDF_ANNOT_AACTION_FORMAT),
            calculate: script(FPDF_ANNOT_AACTION_CALCULATE),
          ),
  );
});

/// `applicant.r_full_name1[0]` reads better as `Full name`.
String _humanize(String name) {
  final words = name
      .split('.')
      .last
      .replaceAll(RegExp(r'\[\d+\]'), '')
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll(RegExp(r'[_\-]+'), ' ')
      .toLowerCase()
      .replaceAll(RegExp(r'^\w (?=\w{2})| ?\d+$'), '')
      .trim();
  if (words.startsWith(RegExp(r'init(ial)?s?$'))) return 'Initials';
  return words.isEmpty ? 'Field' : words[0].toUpperCase() + words.substring(1);
}

/// Fills fields one after the other. PDFium redraws them exactly as the form's author styled them. [pages] are any others
/// that show copies of them, for PDFium only redraws what is on pages that are open.
void fillFields(FPDF_DOCUMENT doc, List<FieldFill> fills, {Set<int> pages = const {}}) {
  // PDFium won't write in a field that readers may not change, such as a total, nor turn a radio button off. Both are
  // told by flags, which it only looks at when it opens the form.
  final held = [
    for (final (field, change) in fills)
      if (field.type == FieldType.text && field.readOnly)
        (field, FPDF_FORMFLAG_READONLY)
      else if (field.type == FieldType.radio && change.checked == false)
        (field, _isRadio | _staysOn),
  ];
  void setFlags({required bool on}) => _onFields(doc, {for (final (field, _) in held) field.page}, (form, find) {
    for (final (field, flags) in held) {
      final annot = find(field).annot, now = pdf.FPDFAnnot_GetFormFieldFlags(form, annot);
      pdf.FPDFAnnot_SetFormFieldFlags(form, annot, on ? now | flags : now & ~flags);
    }
  });
  if (held.isNotEmpty) setFlags(on: false);
  try {
    _onFields(doc, {for (final (field, _) in fills) field.page, ...pages}, (form, find) {
      for (final (field, change) in fills) {
        final (:page, :annot) = find(field);
        _fill(form, page, annot, field, change);
      }
    });
  } finally {
    if (held.isNotEmpty) setFlags(on: true);
  }
}

const _staysOn = 1 << 14, _isRadio = 1 << 15;

void _fill(FPDF_FORMHANDLE form, FPDF_PAGE page, FPDF_ANNOTATION annot, PdfField field, FieldChange change) {
  if (change.text case final text?) {
    if (pdf.FORM_SetFocusedAnnot(form, annot) == 0) {
      throw EngineException('"${field.label}" can\'t be edited.');
    }
    pdf.FORM_SelectAllText(form, page);
    using((a) => pdf.FORM_ReplaceSelection(form, page, a.wide(text)));
  } else if (change.option case final option?) {
    pdf.FORM_SetFocusedAnnot(form, annot);
    pdf.FORM_SetIndexSelected(form, page, option, change.checked! ? 1 : 0);
  } else if ((pdf.FPDFAnnot_IsChecked(form, annot) != 0) != change.checked) {
    using((a) {
      final r = a<FS_RECTF>();
      pdf.FPDFAnnot_GetRect(annot, r);
      final x = (r.ref.left + r.ref.right) / 2, y = (r.ref.bottom + r.ref.top) / 2;
      pdf.FORM_OnMouseMove(form, page, 0, x, y);
      pdf.FORM_OnLButtonDown(form, page, 0, x, y);
      pdf.FORM_OnLButtonUp(form, page, 0, x, y);
    });
  }
  pdf.FORM_ForceToKillFocus(form);
}

typedef _Found = ({FPDF_PAGE page, FPDF_ANNOTATION annot});

/// Runs [body] with all of [pages] open at once, and a way to find fields on them.
void _onFields(
  FPDF_DOCUMENT doc,
  Set<int> pages,
  void Function(FPDF_FORMHANDLE form, _Found Function(PdfField field) find) body,
) => _withForm(doc, (form) {
  final open = <int, FPDF_PAGE>{}, held = <FPDF_ANNOTATION>[];
  void next(List<int> rest) {
    if (rest.isNotEmpty) {
      return _withFormPage(doc, form, rest.first, (page) {
        open[rest.first] = page;
        next(rest.sublist(1));
      });
    }
    try {
      body(form, (field) {
        final page = open[field.page]!, annot = _locate(form, page, field);
        if (annot == nullptr) throw EngineException('"${field.label}" could not be found on this page.');
        held.add(annot);
        return (page: page, annot: annot);
      });
    } finally {
      held.forEach(pdf.FPDFPage_CloseAnnot);
    }
  }

  next(pages.toList());
});

FPDF_ANNOTATION _locate(FPDF_FORMHANDLE form, FPDF_PAGE page, PdfField field) {
  final origin = PageOrigin.of(page);
  return using((a) {
    final r = a<FS_RECTF>();
    for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
      final annot = pdf.FPDFPage_GetAnnot(page, i);
      if (annot == nullptr) continue;
      if (pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET &&
          readWide((b, n) => pdf.FPDFAnnot_GetFormFieldName(form, annot, b, n)) == field.name) {
        pdf.FPDFAnnot_GetRect(annot, r);
        final at = origin.toRaw(field.rect);
        if ((r.ref.left - at.left).abs() < 0.5 && (r.ref.bottom - at.bottom).abs() < 0.5) return annot;
      }
      pdf.FPDFPage_CloseAnnot(annot);
    }
    return nullptr;
  });
}

/// Where fields that can be seen are on a page, in raw page coordinates.
List<PdfRect> fieldBoxes(FPDF_PAGE page) => using((a) {
  final r = a<FS_RECTF>();
  return [
    for (final (_, annot) in _widgets(page))
      if (pdf.FPDFAnnot_GetFlags(annot) & (FPDF_ANNOT_FLAG_HIDDEN | FPDF_ANNOT_FLAG_NOVIEW) == 0 &&
          pdf.FPDFAnnot_GetRect(annot, r) != 0)
        PdfRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom),
  ];
});

/// Turns fields and marks into ordinary page content that can no longer be changed. [forPrinter] leaves out those that
/// say they are only for the screen.
void flattenDocument(FPDF_DOCUMENT doc, {bool forPrinter = false}) {
  final pages = [for (var n = 1; n <= pdf.FPDF_GetPageCount(doc); n++) n];
  for (final n in pages) {
    _stateSize(doc, n);
  }
  flattenPages(doc, pages, forPrinter: forPrinter);
}

/// Makes the fields and marks of [pages] part of what is printed on them, looking as they do in the app.
void flattenPages(FPDF_DOCUMENT doc, Iterable<int> pages, {bool forPrinter = false}) {
  _settleFields(doc, pages, forPrinter: forPrinter);
  for (final n in pages) {
    final (done, hasMore) = withPage(doc, n, (page) {
      settleAppearances(page);
      final hasMore = _hasLooks(page, forPrinter: forPrinter);
      return (pdf.FPDFPage_Flatten(page, forPrinter ? FLAT_PRINT : FLAT_NORMALDISPLAY), hasMore);
    });
    // They go in as a drawing at the end. A page cut off in the middle of an instruction swallows that.
    if (done == FLATTEN_FAIL || hasMore && !withPage(doc, n, _endsInDrawing)) {
      throw EngineException("Page $n is damaged in a way that keeps it from being made final. Nothing was changed.");
    }
  }
}

/// Whether anything lies on the page that becomes part of it. Links don't, for example.
bool _hasLooks(FPDF_PAGE page, {required bool forPrinter}) {
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    try {
      final flags = pdf.FPDFAnnot_GetFlags(annot);
      if (flags & FPDF_ANNOT_FLAG_HIDDEN != 0 || pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_POPUP) continue;
      if (forPrinter ? flags & FPDF_ANNOT_FLAG_PRINT == 0 : flags & FPDF_ANNOT_FLAG_NOVIEW != 0) continue;
      final look = readWide((b, n) => pdf.FPDFAnnot_GetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, b, n));
      if (look.trim().isNotEmpty) return true;
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }
  return false;
}

bool _endsInDrawing(FPDF_PAGE page) {
  final last = pdf.FPDFPage_GetObject(page, pdf.FPDFPage_CountObjects(page) - 1);
  return last != nullptr && pdf.FPDFPageObj_GetType(last) == FPDF_PAGEOBJ_FORM;
}

/// Gives the fields on [pages] the look that the app shows. In a file they may still have that of an older answer, or none
/// at all, if whoever filled them in left the drawing to others.
void _settleFields(FPDF_DOCUMENT doc, Iterable<int> pages, {required bool forPrinter}) {
  // Boxes can be on a page without the document knowing of a form.
  final hasForm = pdf.FPDF_GetFormType(doc) != 0;
  // On paper a list to choose from is what was chosen, without the arrow that opens it.
  final chosen = <int, Map<int, String>>{};
  if (hasForm) {
    _withForm(doc, (form) {
      for (final n in pages) {
        withPage(doc, n, (page) {
          for (final (i, annot) in _widgets(page)) {
            final type = pdf.FPDFAnnot_GetFormFieldType(form, annot);
            // Many forms forget to say that their fields are to be printed. Someone who filled one in expects it.
            if (forPrinter && type != FPDF_FORMFIELD_PUSHBUTTON) {
              pdf.FPDFAnnot_SetFlags(annot, pdf.FPDFAnnot_GetFlags(annot) | FPDF_ANNOT_FLAG_PRINT);
            }
            if (type != FPDF_FORMFIELD_COMBOBOX) continue;
            final picked = [
              for (var o = 0; o < pdf.FPDFAnnot_GetOptionCount(form, annot); o++)
                if (pdf.FPDFAnnot_IsOptionSelected(form, annot, o) != 0) o,
            ].firstOrNull;
            (chosen[n] ??= {})[i] = readWide(
              (b, size) => picked == null
                  ? pdf.FPDFAnnot_GetFormFieldValue(form, annot, b, size)
                  : pdf.FPDFAnnot_GetOptionLabel(form, annot, picked, b, size),
            );
          }
        });
      }
    });
  }
  using((a) {
    void set(FPDF_ANNOTATION annot, String key, String value) =>
        pdf.FPDFAnnot_SetStringValue(annot, a.bytes(key).cast(), a.wide(value));
    for (final n in pages) {
      withPage(doc, n, (page) {
        for (final (i, annot) in _widgets(page)) {
          // A box that doesn't say whether it is ticked shows no tick, but would come out with one.
          if (readWide((b, size) => pdf.FPDFAnnot_GetStringValue(annot, a.bytes('AS').cast(), b, size)).isEmpty) {
            set(annot, 'AS', 'Off');
          }
          if (chosen[n]?[i] case final text?) {
            set(annot, 'FT', 'Tx');
            set(annot, 'V', text);
          }
        }
      });
    }
  });
  if (hasForm) {
    _withForm(doc, (form) {
      final bitmap = pdf.FPDFBitmap_Create(1, 1, 0);
      try {
        for (final n in pages) {
          // The looks are written while drawing.
          _withFormPage(doc, form, n, (page) => pdf.FPDF_FFLDraw(form, bitmap, page, 0, 0, 1, 1, 0, 0));
        }
      } finally {
        pdf.FPDFBitmap_Destroy(bitmap);
      }
    });
  }
}

/// The form fields on [page], with their places among its marks.
Iterable<(int, FPDF_ANNOTATION)> _widgets(FPDF_PAGE page) sync* {
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    try {
      if (pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) yield (i, annot);
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }
}

/// Writes the size of page [n], as it is shown, on the page itself. A file may state it once for many pages, or crop to more
/// than there is. While flattening, PDFium takes the page at its word, and a US Letter one where it says nothing.
void _stateSize(FPDF_DOCUMENT doc, int n) => using((a) {
  final r = a<FS_RECTF>(), side = a<Float>(4);
  (double, double, double, double)? shown() => withPage(
    doc,
    n,
    (page) => pdf.FPDF_GetPageBoundingBox(page, r) == 0 ? null : (r.ref.left, r.ref.bottom, r.ref.right, r.ref.top),
  );
  final seen = shown();
  if (seen == null) return;
  final hasSize = withPage(doc, n, (p) => pdf.FPDFPage_GetMediaBox(p, side, side + 1, side + 2, side + 3) != 0);
  if (!hasSize) {
    // Uncropped, a page shows all it has.
    withPage(doc, n, (page) => pdf.FPDFPage_SetCropBox(page, -1e6, -1e6, 1e6, 1e6));
    final (left, bottom, right, top) = shown() ?? seen;
    withPage(doc, n, (page) => pdf.FPDFPage_SetMediaBox(page, left, bottom, right, top));
  }
  final (left, bottom, right, top) = seen;
  withPage(doc, n, (page) => pdf.FPDFPage_SetCropBox(page, left, bottom, right, top));
});
