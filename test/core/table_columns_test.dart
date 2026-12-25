import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/table_columns.dart';

ColumnWish wish(double least, double most, {double? pixels, double? share}) =>
    ColumnWish()
      ..least = least
      ..most = most
      ..pixels = pixels
      ..share = share;

void main() {
  test('gives columns what the sender wrote down', () {
    // An icon, the text and a part of the table.
    final wishes = [
      wish(10, 50, pixels: 36),
      wish(40, 900),
      wish(10, 20, share: 0.25),
    ];
    expect(columnWidths(wishes, 400), [36, 264, 100]);
  });

  test('gives long texts more room than short ones', () {
    expect(columnWidths([wish(20, 100), wish(20, 300)], 220), [60, 160]);
  });

  test('spreads what nobody asked for', () {
    expect(columnWidths([wish(5, 10), wish(5, 30)], 80), [20, 60]);
    // Empty columns around a fixed one keep it in the middle.
    expect(
      columnWidths([wish(0, 0), wish(9, 9, pixels: 60), wish(0, 0)], 100),
      [20, 60, 20],
    );
    expect(
      columnWidths([wish(1, 9, pixels: 20), wish(1, 9, pixels: 30)], 100),
      [40, 60],
    );
    expect(columnWidths([wish(0, 0, share: 0)], 50), [50]);
  });

  test('stays inside the table when even the words do not fit', () {
    expect(columnWidths([wish(100, 100), wish(300, 300)], 200), [50, 150]);
    expect(columnWidths([wish(0, 0)], 0), [0]);
  });

  test('makes a table as wide as its content', () {
    expect(tableWidth([wish(5, 10), wish(5, 9, pixels: 30)], 400), 40);
    expect(tableWidth([wish(5, 50, share: 0.5), wish(5, 90)], 400), 180);
    expect(tableWidth([wish(5, 50, share: 1), wish(5, 9)], 400), 400);
    expect(tableWidth([wish(5, 900)], 400), 400);
  });
}
