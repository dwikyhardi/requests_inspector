import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/shared_widgets/request_details_page.dart';

void main() {
  testWidgets('copied text has no control characters', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final controller =
        InspectorController(
            enabled: true,
            showInspectorOn: ShowInspectorOn.Both,
          )
          ..clearAllRequests()
          ..selectedRequest = RequestDetails(
            url: 'https://a.example/graphql',
            requestMethod: RequestMethod.POST,
            statusCode: 200,
            requestBody: {
              'query': 'query A {\r\n\ta\x1b[31m\x00\x7f\u009b\rb 👩‍💻\n}',
            },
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
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('GraphQL Query'),
          matching: find.byType(ExpansionTile),
        ),
        matching: find.byIcon(Icons.copy),
      ),
    );
    expect(copied, 'query A {\n\ta[31m\nb 👩‍💻\n}');
    await tester.pumpAndSettle();
  });
}
