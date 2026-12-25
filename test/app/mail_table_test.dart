import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/mail_table.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget box(String name, double width, double height) =>
      SizedBox(key: ValueKey(name), width: width, height: height);

  Future<void> show(
    WidgetTester tester,
    MailTable table, {
    double width = 300,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: table,
        ),
      ),
    ),
  );

  Rect at(WidgetTester tester, String name) =>
      tester.getRect(find.byKey(ValueKey(name)));

  testWidgets('puts cells into columns and rows', (tester) async {
    await show(
      tester,
      MailTable(
        spacing: 2,
        children: [
          MailCell(row: 0, column: 0, child: box('a', 50, 10)),
          MailCell(row: 0, column: 1, height: 30, child: box('b', 60, 20)),
          MailCell(row: 1, column: 0, columns: 2, child: box('c', 120, 10)),
        ],
      ),
    );
    final [a, b, c] = [
      for (final name in ['a', 'b', 'c']) at(tester, name),
    ];
    expect(a.topLeft, const Offset(2, 2));
    expect(a.height, 30);
    expect(b.left, a.right + 2);
    expect(c.top, 34);
    // The cell below is wider: both columns grew.
    expect(c.width, 120);
    expect(c.right, b.right);
    expect(tester.getSize(find.byType(MailTable)), const Size(124, 46));
  });

  testWidgets('gives columns the widths the sender wrote', (tester) async {
    MailTable table(double pixels) => MailTable(
      width: 200,
      children: [
        MailCell(row: 0, column: 0, pixels: pixels, child: box('a', 10, 10)),
        MailCell(row: 1, column: 0, pixels: 20, child: box('b', 10, 10)),
        MailCell(row: 0, column: 1, rows: 2, child: box('c', 10, 50)),
      ],
    );
    await show(tester, table(40));
    expect(at(tester, 'a').width, 40);
    expect(at(tester, 'c'), const Rect.fromLTWH(40, 0, 160, 50));
    expect(at(tester, 'b').bottom, 50);
    // A change of the design moves them.
    await show(tester, table(70));
    expect(at(tester, 'a').width, 70);
  });

  testWidgets('shares and room that is short', (tester) async {
    await show(
      tester,
      const MailTable(
        width: 600,
        children: [
          MailCell(
            row: 0,
            column: 0,
            share: 0.25,
            child: SizedBox(key: ValueKey('a'), height: 10),
          ),
          MailCell(
            row: 0,
            column: 1,
            share: 0.75,
            child: SizedBox(key: ValueKey('b'), height: 10),
          ),
        ],
      ),
    );
    expect(at(tester, 'a').width, 75);
    expect(at(tester, 'b').right, 300);
  });

  testWidgets('tells how large it is', (tester) async {
    await show(
      tester,
      const MailTable(
        children: [
          MailCell(
            row: 0,
            column: 0,
            child: MailTable(
              width: 90,
              children: [
                MailCell(row: 0, column: 0, child: SizedBox(width: 30)),
              ],
            ),
          ),
          MailCell(row: 0, column: 1, child: MailTable(children: [])),
        ],
      ),
    );
    final box = tester.renderObject<RenderBox>(find.byType(MailTable).first);
    expect(box.getMinIntrinsicWidth(double.infinity), 30);
    expect(box.getMaxIntrinsicWidth(double.infinity), 90);
    expect(box.getMinIntrinsicHeight(100), 0);
    expect(box.getMaxIntrinsicHeight(100), 0);
    // Text beside a table does not line up with the words inside.
    expect(
      box.getDryBaseline(const BoxConstraints(), TextBaseline.alphabetic),
      isNull,
    );
  });

  test('a cell names the table it has to be in', () {
    const cell = MailCell(row: 0, column: 0, child: SizedBox());
    expect(cell.debugTypicalAncestorWidgetClass, MailTable);
  });
}
