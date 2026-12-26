import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';

void main() {
  /// Opens the inspector on a request.
  Future<InspectorController> open(
    WidgetTester tester, {
    dynamic requestBody,
    dynamic responseBody,
    bool isTreeView = true,
    String query = '',
  }) async {
    await tester.pumpWidget(
      RequestsInspector(
        showInspectorOn: ShowInspectorOn.None,
        defaultTreeViewEnabled: isTreeView,
        child: const SizedBox(),
      ),
    );
    final controller = InspectorController()
      ..showInspector()
      ..selectedRequest = RequestDetails(
        url: 'https://one.example/x',
        requestMethod: RequestMethod.POST,
        statusCode: 200,
        sentTime: DateTime(2026, 1, 2, 3, 4, 5), // Shown, so also searched.
        requestBody: requestBody,
        responseBody: responseBody,
      )
      ..toggleSearchVisibility();
    await tester.pumpAndSettle();
    controller.updateSearchQuery(query);
    await tester.pumpAndSettle();
    return controller;
  }

  List<TextSpan> highlights(WidgetTester tester, {bool isActive = false}) {
    final found = <TextSpan>[];
    for (final text in tester.widgetList<SelectableText>(
      find.byType(SelectableText),
    )) {
      text.textSpan?.visitChildren((span) {
        final color = span.style?.backgroundColor;
        if (color == Colors.orange || color == Colors.yellow && !isActive) {
          found.add(span as TextSpan);
        }
        return true;
      });
    }
    return found;
  }

  double offset(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position
      .pixels;

  for (final isTreeView in [true, false]) {
    testWidgets('a match does not repeat characters, tree: $isTreeView', (
      tester,
    ) async {
      final controller = await open(
        tester,
        isTreeView: isTreeView,
        responseBody: {'n': 1000},
        query: '00',
      );
      expect(find.textContaining('1000'), findsOneWidget);
      expect(find.textContaining('10000'), findsNothing);
      expect(controller.totalMatches, 1);
      expect(highlights(tester), hasLength(1));
    });

    testWidgets('only a step scrolls to the match, tree: $isTreeView', (
      tester,
    ) async {
      final controller = await open(
        tester,
        isTreeView: isTreeView,
        responseBody: {
          'first': 'needle',
          for (var i = 0; i < 80; i++) 'row$i': i,
        },
        query: 'needle',
      );
      final start = offset(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      await tester.pumpAndSettle();
      final scrolled = offset(tester);
      expect(scrolled, greaterThan(start + 500));

      controller.addNewRequest(
        RequestDetails(
          url: 'https://one.example/other',
          requestMethod: RequestMethod.GET,
        ),
      );
      await tester.pumpAndSettle();
      expect(offset(tester), scrolled);

      controller.nextMatch();
      await tester.pumpAndSettle();
      expect(offset(tester), start);
    });
  }

  for (final query in ['{', 'user {', '}', 'user']) {
    testWidgets('each match of "$query" in a GraphQL query can be reached', (
      tester,
    ) async {
      final controller = await open(
        tester,
        requestBody: {'query': 'query GetUser { user { name } }'},
        query: query,
      );
      final total = controller.totalMatches;
      expect(total, 2);
      expect(highlights(tester), hasLength(total));
      for (var i = 0; i < total; i++) {
        expect(highlights(tester, isActive: true), hasLength(1));
        controller.nextMatch();
        await tester.pumpAndSettle();
      }
    });
  }

  for (final (kind, requestBody, responseBody) in [
    (
      'JSON',
      null,
      {
        'user': {'name': 'needle'},
      },
    ),
    ('GraphQL', {'query': 'query A { user { needle } }'}, null),
  ]) {
    testWidgets('a $kind block with the match can be folded', (tester) async {
      final controller = await open(
        tester,
        requestBody: requestBody,
        responseBody: responseBody,
        query: 'needle',
      );
      expect(highlights(tester), hasLength(1));
      await tester.tap(find.byIcon(Icons.arrow_right).last);
      await tester.pumpAndSettle();
      expect(highlights(tester), isEmpty);

      controller.nextMatch();
      await tester.pumpAndSettle();
      expect(highlights(tester), hasLength(1));
    });
  }

  testWidgets('Run counts the matches of the new response', (tester) async {
    final controller = await open(
      tester,
      responseBody: ['zebra', 'zebra'],
      query: 'zebra',
    );
    expect(controller.totalMatches, 2);
    // Without a network, tests get an empty answer.
    await tester.runAsync(controller.runAgain);
    expect(controller.selectedRequest!.responseBody, isNot(contains('zebra')));
    expect(controller.totalMatches, 0);
    expect(controller.currentMatchIndex, -1);
  });

  testWidgets('the search field keeps its text in another tab', (tester) async {
    final controller = await open(
      tester,
      responseBody: 'needle',
      query: 'needle',
    );
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request Details'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'needle',
    );
    expect(controller.searchQuery, 'needle');
  });

  testWidgets('the keyboard opens each time the search opens', (tester) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      expect(tester.testTextInput.isVisible, isTrue, reason: 'open $i');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
    }
  });
}
