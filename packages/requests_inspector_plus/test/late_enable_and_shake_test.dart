import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/helpers/inspector_helper.dart';
import 'package:requests_inspector_plus/src/shake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> send() async {
    final dio = Dio()..interceptors.add(RequestsInspectorInterceptor());
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) =>
            handler.resolve(Response(requestOptions: options), true),
      ),
    );
    await dio.get('https://one.example/');
  }

  testWidgets('a request before the widget does not turn the inspector off', (
    tester,
  ) async {
    await tester.runAsync(send);
    final early = InspectorController();
    expect(early.requestsList, isEmpty);

    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      RequestsInspector(
        navigatorKey: navigatorKey,
        showInspectorOn: ShowInspectorOn.None,
        defaultIsDarkMode: false,
        child: MaterialApp(navigatorKey: navigatorKey, home: const SizedBox()),
      ),
    );
    expect(InspectorController(), same(early));
    expect(early.isDarkMode, isFalse);
    expect(early.liveViewer.isAllowed, isTrue);

    await tester.runAsync(send);
    expect(early.requestsList, hasLength(1));

    final edited = early.editRequest(early.requestsList.single);
    await tester.pumpAndSettle();
    expect(find.byType(RequestStopperEditorDialog), findsOneWidget);
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(await edited, isNull);
  });

  // `flutter test --dart-define=dart.vm.product=true` checks a release build.
  testWidgets('the inspector is on by default, except in release builds', (
    tester,
  ) async {
    InspectorController().dispose();
    await tester.pumpWidget(
      const RequestsInspector(
        showInspectorOn: ShowInspectorOn.None,
        child: SizedBox(),
      ),
    );
    expect(find.byType(Banner), kReleaseMode ? findsNothing : findsOneWidget);
    await tester.runAsync(send);
    expect(InspectorController().requestsList, hasLength(kReleaseMode ? 0 : 1));
  });

  test('nothing is kept while the inspector is off', () async {
    final controller = InspectorController(enabled: false);
    addTearDown(controller.dispose);
    await send();
    expect(controller.requestsList, isEmpty);
    expect(controller.liveViewer.isAllowed, isFalse);
  });

  test('a failed request has the colour of an error', () {
    expect(InspectorHelper.specifyStatusCodeColor(0), Colors.red[400]);
    expect(InspectorHelper.specifyStatusCodeColor(200), Colors.green[400]);
  });

  group('shaking', () {
    const channel = EventChannel(
      'dev.fluttercommunity.plus/sensors/accelerometer',
    );
    late MockStreamHandlerEventSink sink;
    late void Function(MockStreamHandlerEventSink) onListen;

    setUp(() {
      onListen = (_) {};
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/sensors/method'),
        (_) async => null,
      );
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            sink = events;
            onListen(events);
          },
        ),
      );
    });

    test('does nothing on a phone without a sensor', () async {
      onListen = (events) => events.error(code: 'NO_SENSOR');
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final detector = ShakeDetector.autoStart(
          onPhoneShake: () {},
          minimumShakeCount: 3,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        detector.stopListening();
      }, (error, _) => errors.add(error));
      expect(errors, isEmpty);
    });

    test('starts to count again after it opened the inspector', () async {
      var opened = 0;
      final detector = ShakeDetector.autoStart(
        onPhoneShake: () => opened++,
        minimumShakeCount: 2,
      );
      addTearDown(detector.stopListening);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      Future<void> bump() async {
        await Future<void>.delayed(const Duration(milliseconds: 510));
        sink.success([100.0, 0.0, 0.0, 0.0]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      await bump();
      await bump();
      expect(opened, 1);
      await bump();
      expect(opened, 1);
      await bump();
      expect(opened, 2);
    });
  });
}
