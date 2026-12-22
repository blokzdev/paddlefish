/// Reads and fills interactive form fields (AcroForms).
library;

import 'dart:ffi';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'native.dart';

enum FieldType { text, checkbox, radio, dropdown, list, button, signature }

class FormField {
  const FormField({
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

/// Every field in the document, page by page, in the order the form's author laid them out.
List<FormField> readFields(FPDF_DOCUMENT doc) {
  if (pdf.FPDF_GetFormType(doc) == 0) return const [];
  return _withForm(doc, (form) {
    final fields = <FormField>[];
    for (var number = 1; number <= pdf.FPDF_GetPageCount(doc); number++) {
      _withFormPage(doc, form, number, (page) {
        final origin = PageOrigin.of(page);
        for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
          final annot = pdf.FPDFPage_GetAnnot(page, i);
          if (annot == nullptr) continue;
          final field = pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET
              ? _readField(form, annot, number, i, origin)
              : null;
          if (field != null) fields.add(field);
          pdf.FPDFPage_CloseAnnot(annot);
        }
      });
    }
    return fields;
  });
}

FormField? _readField(FPDF_FORMHANDLE form, FPDF_ANNOTATION annot, int page, int index, PageOrigin origin) =>
    using((a) {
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
      final size = a<Float>();
      pdf.FPDFAnnot_GetFontSize(form, annot, size);
      return FormField(
        page: page,
        index: index,
        name: name,
        label: label.isEmpty ? _humanize(name) : label,
        type: type,
        rect: origin.toPage(PdfRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom)),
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
      );
    });

/// `applicant.full_name[0]` reads better as `Full name`.
String _humanize(String name) {
  final last = name.split('.').last.replaceAll(RegExp(r'\[\d+\]'), '');
  final words = last
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll(RegExp(r'[_\-]+'), ' ')
      .trim()
      .toLowerCase();
  return words.isEmpty ? 'Field' : words[0].toUpperCase() + words.substring(1);
}

/// Fills one field. PDFium redraws it, and every copy of it, exactly as the form's author styled it.
void fillField(FPDF_DOCUMENT doc, FormField field, FieldChange change) => _withForm(
  doc,
  (form) => _withFormPage(doc, form, field.page, (page) {
    final annot = _locate(form, page, field);
    if (annot == nullptr) throw EngineException('"${field.label}" could not be found on this page.');
    try {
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
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }),
);

FPDF_ANNOTATION _locate(FPDF_FORMHANDLE form, FPDF_PAGE page, FormField field) {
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

/// Turns fields and marks into ordinary page content that can no longer be changed.
void flattenDocument(FPDF_DOCUMENT doc) {
  for (var n = 1; n <= pdf.FPDF_GetPageCount(doc); n++) {
    withPage(doc, n, (page) {
      settleAppearances(page);
      if (pdf.FPDFPage_Flatten(page, 0) == 0) throw EngineException('Page $n could not be flattened.');
    });
  }
}
