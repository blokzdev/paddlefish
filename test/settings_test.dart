import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the reader text size can be read back at its limits', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    settings.readerSize = 1;
    expect(settings.readerSize, 14);
    settings.readerSize = 99;
    expect(settings.readerSize, 34);
  });

  test('a size saved as a whole number still works', () async {
    SharedPreferences.setMockInitialValues({'readerSize': 14});
    expect(Settings(await SharedPreferences.getInstance()).readerSize, 14);
  });
}
