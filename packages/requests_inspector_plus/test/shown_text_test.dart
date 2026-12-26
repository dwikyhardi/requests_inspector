import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/json_pretty_converter.dart';
import 'package:requests_inspector_plus/src/shared_widgets/request_details_page.dart';

class _Dto {
  Map<String, dynamic> toJson() => {'a': 1};
}

void main() {
  String convert(dynamic value) => JsonPrettyConverter().convert(value);

  group('the text of', () {
    test('a number or a bool is text', () {
      expect(convert(42), '42');
      expect(convert(true), 'true');
    });

    test('a String is the String itself, but JSON is formatted', () {
      expect(convert('<p>\n"a"</p>'), '<p>\n"a"</p>');
      expect(convert('{"a":1}'), '{\n  "a": 1\n}');
      expect(convert('{a}'), '{a}');
    });

    test('JSON in a String keeps numbers that Dart can not hold', () {
      for (final text in [
        '{"id":12345678901234567890123}',
        '{"n":0.12345678901234567890}',
        '{"n":123456789.123456789}',
        '{"n":1e999}',
      ]) {
        expect(convert(text), text);
      }
    });

    test('many long numbers do not freeze the page', () {
      final pairs = [
        for (var i = 0; i < 8000; i++)
          '[106.${123456789011 + i * 10},100.${987654321011 - i * 10}]',
      ];
      final watch = Stopwatch()..start();
      final isFormatted = convert('$pairs').startsWith('[\n  [');
      expect(isFormatted, isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('form data has every field and file', () {
      final form = FormData()
        ..fields.addAll(const [
          MapEntry('tags', 'one'),
          MapEntry('tags', 'two'),
        ])
        ..files.addAll([
          for (final name in ['a.txt', 'b.txt'])
            MapEntry('tags', MultipartFile.fromString('x', filename: name)),
        ]);
      expect(
        convert(form),
        'FormData:\n[\n  {"tags": "one"},\n  {"tags": "two"},\n'
        '  {"tags": "a.txt"},\n  {"tags": "b.txt"}\n]',
      );
    });

    test('an object is its JSON at every depth', () {
      final text = convert({
        'direct': _Dto(),
        'list': [_Dto()],
        'at': {'at': DateTime(2026)},
      });
      expect(text, isNot(contains('Instance of')));
      expect(RegExp('"a": 1').allMatches(text), hasLength(2));
      expect(text, contains('"at": "2026-01-01 00:00:00.000"'));
    });
  });

  group('the details page', () {
    late InspectorController controller;
    String? copied;

    setUp(() {
      controller = InspectorController(
        enabled: true,
        showInspectorOn: ShowInspectorOn.None,
      );
      addTearDown(controller.dispose);
      copied = null;
    });

    Future<void> open(
      WidgetTester tester, {
      required bool isTreeView,
      dynamic requestBody,
      dynamic responseBody,
    }) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      if (controller.isTreeView != isTreeView) {
        controller.toggleInspectorJsonView();
      }
      controller.selectedRequest = RequestDetails(
        url: 'https://one.example/x',
        requestMethod: RequestMethod.POST,
        statusCode: 200,
        requestBody: requestBody,
        responseBody: responseBody,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChangeNotifierProvider<InspectorController>.value(
              value: controller,
              child: const Column(children: [RequestDetailsPage()]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<String> expand(WidgetTester tester, String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      return [
        for (final text in tester.widgetList<SelectableText>(
          find.byType(SelectableText),
        ))
          text.data ?? text.textSpan!.toPlainText(),
      ].join('\n');
    }

    for (final isTreeView in [true, false]) {
      for (final body in [true, 42]) {
        testWidgets('shows the response $body, tree: $isTreeView', (
          tester,
        ) async {
          await open(tester, isTreeView: isTreeView, responseBody: body);
          expect(await expand(tester, 'Response Body'), '$body');
        });
      }

      testWidgets('shows and finds the JSON of objects, tree: $isTreeView', (
        tester,
      ) async {
        await open(
          tester,
          isTreeView: isTreeView,
          requestBody: {
            'login': _Dto(),
            'when': {'at': DateTime(2026)},
          },
        );
        final shown = await expand(tester, 'Request Body');
        expect(shown, contains('2026-01-01'));
        expect(shown, contains('"a"'));
        expect(shown, isNot(contains('Instance of')));
        controller.updateSearchQuery('2026');
        expect(controller.totalMatches, 1);
      });
    }

    testWidgets('copies the address as it is', (tester) async {
      await open(tester, isTreeView: true);
      await tester.tap(find.byIcon(Icons.copy).first);
      expect(copied, 'https://one.example/x');
      await tester.pumpAndSettle();
    });

    testWidgets('copies the address of a GraphQL request without a name', (
      tester,
    ) async {
      await open(tester, isTreeView: true, requestBody: {'query': '{ a }'});
      await tester.tap(find.byIcon(Icons.copy).first);
      expect(copied, 'https://one.example/x');
      await tester.pumpAndSettle();
    });

    testWidgets('tells a text from an empty list or object', (tester) async {
      await open(
        tester,
        isTreeView: true,
        responseBody: {'s': '[]', 'l': [], 'o': '{}', 'm': {}},
      );
      expect(
        await expand(tester, 'Response Body'),
        '"s" : "[]",\n"l" : [],\n"o" : "{}",\n"m" : {},',
      );
      controller.updateSearchQuery('"');
      expect(controller.totalMatches, 12);
    });

    testWidgets('shows the size of a small file', (tester) async {
      await open(
        tester,
        isTreeView: true,
        requestBody: FormData()
          ..files.addAll([
            for (final size in [10, 1900])
              MapEntry(
                'f',
                MultipartFile.fromString('x' * size, filename: 'a'),
              ),
          ]),
      );
      final shown = await expand(tester, 'Request Body (Form Data)');
      expect(shown, contains('(10 bytes) - a'));
      expect(shown, contains('(1.9 kb) - a'));
    });
  });

  group('the search of the list', () {
    late InspectorController controller;

    setUp(() {
      controller = InspectorController(
        enabled: true,
        showInspectorOn: ShowInspectorOn.None,
      );
      addTearDown(controller.dispose);
    });

    List<String> find(String text) {
      controller.searchForRequests(text);
      return [for (final e in controller.filteredRequestsList) e.requestName];
    }

    void add(String name, dynamic body) => controller.addNewRequest(
      RequestDetails(
        requestName: name,
        requestMethod: RequestMethod.GET,
        url: 'https://one.example/',
        responseBody: body,
      ),
    );

    test('goes on after a response that JSON can not hold', () {
      add('stream', ResponseBody.fromString('', 200));
      add('other', {'id': 1});
      expect(find('other'), ['other']);
      expect(find('"id":1'), ['other']);
    });

    test('does not find "null" in a missing response', () {
      add('empty', null);
      expect(find('null'), isEmpty);
    });
  });
}
