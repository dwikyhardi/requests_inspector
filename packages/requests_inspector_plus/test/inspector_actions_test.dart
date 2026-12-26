import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/shared_widgets/inspector_option_switch.dart';
import 'package:requests_inspector_plus/src/shared_widgets/run_again_widget.dart';
import 'package:requests_inspector_plus/src/stopper_filters_dialog.dart';

void main() {
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  final webSocket = RequestDetails(
    url: 'wss://one.example',
    requestMethod: RequestMethod.WS,
    responseBody: 'a',
  );

  Future<InspectorController> openInspector(
    WidgetTester tester, {
    Widget child = const SizedBox(),
    bool liveViewer = true,
  }) async {
    await tester.pumpWidget(
      RequestsInspector(
        showInspectorOn: ShowInspectorOn.None,
        liveViewer: liveViewer,
        child: child,
      ),
    );
    final controller = InspectorController()..showInspector();
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('Run says why a request can not be sent again', (tester) async {
    (await openInspector(tester)).selectedRequest = webSocket;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('A WebSocket message can not be sent again.'),
      findsOneWidget,
    );
    expect(find.text('Run'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('Run may finish after its button is gone', (tester) async {
    final running = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunAgainButton(onTap: () => running.future, isDarkMode: true),
        ),
      ),
    );
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    running.complete();
    await tester.pump();
  });

  testWidgets('a WebSocket message is shared as a log', (tester) async {
    final shared = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        shared.add(call);
        return 'done';
      },
    );
    (await openInspector(tester)).selectedRequest = webSocket;
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.share));
    await tester.pumpAndSettle();
    expect(
      (shared.single.arguments as Map)['text'],
      contains('wss://one.example'),
    );
  });

  testWidgets('the Dark Mode switch moves in the open menu', (tester) async {
    // The letters of the test font are wider than those of a phone.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openInspector(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    bool value() => tester
        .widget<InspectorOptionSwitch>(find.byType(InspectorOptionSwitch).first)
        .value;
    expect(value(), isTrue);
    await tester.tap(find.text('Dark Mode'));
    await tester.pumpAndSettle();
    expect(value(), isFalse);
  });

  testWidgets('the status filter of the Stopper takes only digits', (
    tester,
  ) async {
    addTearDown(InspectorController(enabled: true).dispose);
    await tester.pumpWidget(
      const MaterialApp(
        home: StopperFiltersDialog(
          isDarkMode: true,
          stopperType: StopperType.response,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).last, '4x04');
    expect(find.text('404'), findsOneWidget);
    await tester.tap(find.text('Apply'));
    expect(InspectorController().responseStopperFilterStatusCode, 404);
    await tester.pumpAndSettle();
  });

  group('system back', () {
    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    bool leftApp() => calls.any((e) => e.method == 'SystemNavigator.pop');

    for (final liveViewer in [true, false]) {
      testWidgets('closes the inspector first, live viewer: $liveViewer', (
        tester,
      ) async {
        final navigatorKey = GlobalKey<NavigatorState>();
        final controller = await openInspector(
          tester,
          liveViewer: liveViewer,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: const Text('Home'),
          ),
        );
        controller.hideInspector();
        unawaited(
          navigatorKey.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => const Text('Second')),
          ),
        );
        await tester.pumpAndSettle();
        controller.showInspector();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Clear All'));
        await tester.pumpAndSettle();
        await back(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(controller.currentPage.value, 1);

        await back(tester);
        expect(controller.currentPage.value, 0);
        expect(find.text('Second'), findsOneWidget);

        await back(tester);
        expect(find.text('Home'), findsOneWidget);
        expect(leftApp(), isFalse);
        await back(tester);
        expect(leftApp(), isTrue);
      });
    }

    testWidgets('closes an inspector that is inside a route', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: RequestsInspector(
            showInspectorOn: ShowInspectorOn.None,
            child: Text('Home'),
          ),
        ),
      );
      final controller = InspectorController()..showInspector();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear All'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(controller.currentPage.value, 1);
      await back(tester);
      expect(controller.currentPage.value, 0);
      expect(leftApp(), isFalse);
    });

    testWidgets('reaches the inspector on Android', (tester) async {
      Object? reachesApp() => calls
          .where((e) => e.method == 'SystemNavigator.setFrameworkHandlesBack')
          .last
          .arguments;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await openInspector(tester, child: const MaterialApp(home: Text('Home')));
      expect(reachesApp(), isTrue);
      await tester.tap(find.text('Clear All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();
      expect(reachesApp(), isTrue);
    });
  });
}
