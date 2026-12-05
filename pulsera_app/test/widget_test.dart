import 'package:flutter_test/flutter_test.dart';
import 'package:pulsera_app/util.dart';

void main() {
  test('miles agrega comas', () {
    expect(miles(0), '0');
    expect(miles(999), '999');
    expect(miles(12345), '12,345');
    expect(miles(1234567), '1,234,567');
  });
}
