import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:viewer/src/body_view.dart';
import 'package:viewer/src/lines.dart';
import 'package:viewer/src/style.dart';

import 'fonts.dart';

void main() {
  setUpAll(loadFonts);

  Future<void> open(
    WidgetTester tester,
    List<Section> sections, {
    double width = 800,
    double height = 600,
    RegExp? query,
    SectionMatch? match,
  }) async {
    tester.view
      ..physicalSize = Size(width, height)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: viewerTheme,
        home: Scaffold(
          body: BodyView(
            sections: sections,
            query: query,
            activeMatch: match,
            onFold: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// All visible rows as "label: value", from top to bottom.
  List<String> rows(WidgetTester tester) {
    final texts = <double, List<String>>{};
    for (final element in find.byType(RichText).evaluate()) {
      final text = (element.widget as RichText).text.toPlainText(
        includePlaceholders: false,
      );
      if (text.trim().isEmpty || text.runes.first > 0xe000) continue;
      final top = tester.getTopLeft(find.byWidget(element.widget)).dy;
      texts.putIfAbsent(top, () => []).add(text.trim());
    }
    final tops = texts.keys.toList()..sort();
    return [for (final top in tops) texts[top]!.join(': ')];
  }

  testWidgets('nested data opens and closes, and no value changes', (
    tester,
  ) async {
    await open(tester, [
      Section.readable(
        null,
        Lines.json(
          r'{"order_id":12345678901234567890123,"total":1.10,"isPaid":true,'
          r'"customer":{"fullName":"Sample \"S\" customer","phone":null},'
          r'"basketItems":[{"id":"a1","name":"Cake","sizes":["S","M"]},'
          r'{"note":""}],"tags":[],"more":{}}',
        ),
      ),
    ]);
    expect(rows(tester), [
      'Order ID: 12345678901234567890123',
      'Total: 1.10',
      'Is paid: true',
      'Customer',
      'Full name: Sample "S" customer',
      'Phone: null',
      'Basket items: 2 items',
      'Tags: 0 items',
      'More: Empty',
    ]);

    await tester.tap(find.textContaining('2 items', findRichText: true));
    await tester.pumpAndSettle();
    expect(rows(tester).sublist(6, 9), [
      'Basket items: 2 items',
      'Item 1: Cake',
      'Item 2: 1 fields',
    ]);
    await tester.tap(find.textContaining('Item 1', findRichText: true));
    await tester.pumpAndSettle();
    expect(rows(tester).sublist(7, 12), [
      'Item 1',
      'ID: a1',
      'Name: Cake',
      'Sizes: 2 items',
      'Item 2: 1 fields',
    ]);
    await tester.tap(find.textContaining('Item 1', findRichText: true));
    await tester.pumpAndSettle();
    expect(rows(tester)[7], 'Item 1: Cake');
    // An open object closes too.
    await tester.tap(find.textContaining('Customer', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(rows(tester)[3], 'Customer: Sample "S" customer');
  });

  testWidgets('a list outside and single values are readable', (tester) async {
    await open(tester, [
      Section.readable('List', Lines.json('[{"a":1},2]')),
      Section.readable('Number', Lines.json('1.50')),
    ]);
    expect(rows(tester), [
      'List',
      'Item 1: 1 fields',
      'Item 2: 2',
      'Number',
      '1.50',
    ]);
  });

  testWidgets('long values wrap completely, in both views', (tester) async {
    final words = List.generate(80, (i) => 'word$i').join(' ');
    final long = 'x' * 700;
    final json = jsonEncode({'words': words, 'long': long, 'end': 'last'});
    for (final section in [
      Section.readable(null, Lines.json(json)),
      Section(null, Lines.json(json)),
      Section(null, Lines.plain('$words\n$long\nlast')),
    ]) {
      await open(tester, [section], width: 500, height: 2000);
      final shown = rows(tester).join();
      expect('x'.allMatches(shown).length, greaterThanOrEqualTo(700));
      for (var i = 0; i < 80; i++) {
        expect(shown, contains('word$i'));
      }
      expect(shown, contains('last'));
      // Every row fits.
      for (final element in find.byType(RichText).evaluate()) {
        final box = element.renderObject! as RenderBox;
        expect(
          box.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(box.size.width + 1),
          reason: (element.widget as RichText).text.toPlainText(),
        );
      }
    }
  });

  testWidgets('a search match far down is shown', (tester) async {
    final lines = Lines.json(
      jsonEncode([
        for (var i = 0; i < 5000; i++)
          {'created_at': 'day $i', 'text': 'y' * 90},
      ]),
    );
    final query = queryFor('created at": "day 4321')!;
    for (final section in [
      Section.readable('Body', lines),
      Section('Body', lines),
    ]) {
      final sections = [Section('First', Lines.plain('one\ntwo')), section];
      final matches = findMatches(sections, queryFor('day 4321')!);
      expect(matches, hasLength(1));
      await open(tester, sections, query: query, match: matches.single);
      final row = find.textContaining('day 4321', findRichText: true);
      expect(row, findsOneWidget);
      expect(tester.getCenter(row).dy, inInclusiveRange(0, 600));
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('search finds field names in words', () {
    for (final name in ['created_at', 'createdAt', 'created-at']) {
      expect(queryFor('created at')!.hasMatch('"$name"'), isTrue);
      expect(
        queryFor(name.toUpperCase())?.hasMatch('Created at'),
        {'created_at': true, 'createdAt': false, 'created-at': true}[name],
      );
    }
    expect(queryFor('"id": 1')!.hasMatch('{"id":1}'), isTrue);
    expect(queryFor('a.b')!.hasMatch('axb'), isFalse);
    expect(queryFor('  '), isNull);
  });

  testWidgets('the height of the rows adds up exactly', (tester) async {
    final lines = Lines.json(
      jsonEncode({for (var i = 0; i < 300; i++) 'field$i': 'v ' * (i % 90)}),
    );
    for (final section in [
      Section.readable(null, lines),
      Section(null, lines),
    ]) {
      final layout = section.layoutFor(420, TextMetrics(TextScaler.noScaling));
      for (var row = 0; row <= layout.rowCount; row++) {
        final offset = layout.offsetOf(row);
        if (row < layout.rowCount) {
          expect(layout.rowAtOffset(offset), row);
          expect(layout.offsetOf(row + 1), greaterThan(offset));
        }
      }
      expect(layout.offsetOf(layout.rowCount), layout.height);
    }
  });
}
