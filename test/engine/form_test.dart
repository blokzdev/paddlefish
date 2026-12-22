import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/engine/form_engine.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'support.dart';

List<FormField> read(int doc) => readFields(docAt(doc));
void fill(({int doc, FormField field, FieldChange change}) m) => fillField(docAt(m.doc), m.field, m.change);

void main() {
  setUpAll(startEngine);

  test('fills every kind of field and keeps it after saving', () async {
    final doc = await PdfDocument.openFile('test/fixtures/form.pdf');
    final at = await doc.address;
    final fields = await onEngine(read, at);
    FormField f(String name, [int nth = 0]) => fields.where((x) => x.name == name).elementAt(nth);
    expect(fields.map((x) => x.type).toSet(), {
      FieldType.text,
      FieldType.checkbox,
      FieldType.radio,
      FieldType.dropdown,
    });
    expect(f('name').label, 'Full name');
    expect(f('notes').multiline, isTrue);

    for (final (field, change) in [
      (f('name'), const FieldChange.text('Zoë Marchetti')),
      (f('email'), const FieldChange.text('old')),
      (f('email'), const FieldChange.text('')),
      (f('notes'), const FieldChange.text('First line\nSecond line')),
      (f('news'), const FieldChange.checked(true)),
      (f('shift', 1), const FieldChange.checked(true)),
      (f('region'), const FieldChange.option(2)),
    ]) {
      await onEngine(fill, (doc: at, field: field, change: change));
    }
    await doc.reloadPages(pageNumbersToReload: [1]);
    await snap(doc, 1, 'form', scale: 1.5);

    final path = tempPath('form.pdf');
    await onEngine((({int d, String p}) m) => saveDocument(docAt(m.d), m.p), (d: at, p: path));
    await doc.dispose();
    final again = await PdfDocument.openFile(path);
    final saved = await onEngine(read, await again.address);
    FormField s(String name, [int nth = 0]) => saved.where((x) => x.name == name).elementAt(nth);
    expect(s('name').value, 'Zoë Marchetti');
    expect(s('email').value, '');
    expect(s('notes').value, contains('Second line'));
    expect(s('news').checked, isTrue);
    expect([s('shift').checked, s('shift', 1).checked], [false, true]);
    expect(s('region').value, 'East');

    await onEngine((int d) => flattenDocument(docAt(d)), await again.address);
    expect(await onEngine(read, await again.address), isEmpty);
    await again.reloadPages();
    await snap(again, 1, 'form-flat', scale: 1.5);
    await again.dispose();
  });
}
