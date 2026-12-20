import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:viewer/src/backend.dart';
import 'package:viewer/src/body_view.dart';
import 'package:viewer/src/details_pane.dart';
import 'package:viewer/src/home_page.dart';
import 'package:viewer/src/model.dart';
import 'package:viewer/src/request_list.dart';
import 'package:viewer/src/rules.dart';
import 'package:viewer/src/rules_dialog.dart';
import 'package:viewer/src/sidebar.dart';
import 'package:viewer/src/timeline.dart';

import 'fonts.dart';

class FakeBackend implements Backend {
  late void Function(String) onMessage;
  late void Function(bool) onConnection;
  final sent = <Map<String, dynamic>>[];
  final files = <String, String>{};
  String? settings;
  Map<String, List<String>> parts = {};

  void receive(Map<String, dynamic> message) => onMessage(jsonEncode(message));

  @override
  void listen({
    required void Function(String message) onMessage,
    required void Function(bool isConnected) onConnection,
  }) {
    this.onMessage = onMessage;
    this.onConnection = onConnection;
  }

  @override
  void send(String message) => sent.add(jsonDecode(message));

  @override
  Future<String> get(String path) async =>
      (parts[path] ?? defaultParts).join('\n');

  static const defaultParts = [
    '{"content-type":"application/json","Authorization":"***"}',
    '{"page":"1"}',
    '{"name":"Ada"}',
    'null',
    '{"x-response":["yes"]}',
    '{"items":[{"id":1,"text":"needle"},{"id":2}]}',
  ];

  @override
  String? loadSettings() => settings;

  @override
  void saveSettings(String settings) => this.settings = settings;

  @override
  void saveText(String fileName, String text) => files[fileName] = text;

  @override
  void saveSession() => files['session'] = '';

  @override
  Future<String?> openSession() async => null;

  String? chosenFile;

  @override
  Future<String?> openText() async => chosenFile;
}

Map<String, dynamic> source(
  String id, {
  String? name,
  bool control = true,
  bool isOnline = true,
}) => {
  'id': id,
  'name': name ?? id,
  'platform': 'ios',
  'isPhone': true,
  'isOnline': isOnline,
  'control': control,
  'pause': <String, dynamic>{},
  'dropped': 0,
};

Map<String, dynamic> entry(
  int id, {
  String source = 'a',
  String method = 'GET',
  String? url,
  int status = 200,
  String? operation,
  String? viewOnly,
  List<String> labels = const [],
  int? againOf,
  int duration = 12,
  DateTime? sentAt,
}) => {
  'id': id,
  'source': source,
  'method': method,
  'url': url ?? 'https://one.example/items/$id',
  'query': '',
  'name': '',
  'operation': operation,
  'status': status,
  'duration': duration,
  'hasErrors': false,
  'sentAt': (sentAt ?? DateTime(2026)).millisecondsSinceEpoch,
  'requestSize': 10,
  'responseSize': 2000,
  'viewOnly': viewOnly,
  'labels': labels,
  'cut': <String>[],
  'againOf': againOf,
};

void main() {
  late FakeBackend backend;
  late ViewerModel model;

  setUpAll(loadFonts);

  setUp(() {
    backend = FakeBackend();
    model = ViewerModel(backend);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    int count = 30,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    backend
      ..onConnection(true)
      ..receive({
        't': 'sources',
        'items': [source('a', name: 'Phone A'), source('b', name: 'Phone B')],
      })
      ..receive({
        't': 'all',
        'items': [
          for (var i = 1; i <= count; i++)
            entry(
              i,
              source: i.isEven ? 'a' : 'b',
              url: i % 3 == 0 ? 'https://two.example/other/$i' : null,
              method: i % 5 == 0 ? 'POST' : 'GET',
              status: i % 4 == 0 ? 500 : 200,
              operation: i % 10 == 0 ? 'GetUser' : null,
            ),
        ],
      });
    await tester.pumpWidget(ViewerApp(model));
    await tester.pump();
  }

  Finder row(String text) => find.descendant(
    of: find.byType(RequestList),
    matching: find.textContaining(text, findRichText: true),
  );

  testWidgets('fits in wide, middle and narrow windows', (tester) async {
    for (final size in const [
      Size(1440, 900),
      Size(1024, 700),
      Size(660, 500),
      Size(390, 820),
      Size(320, 480),
    ]) {
      await open(tester, size: size);
      for (final view in ['Timeline', 'List']) {
        await tester.tap(find.text(view));
        model.select(model.shown.last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size $view');
        expect(find.byType(DetailsPane), findsOneWidget);
      }
      // The narrow list has no address column.
      expect(
        find.text('Address').evaluate().length,
        size.width > 640 ? 1 : 0,
        reason: '$size',
      );
      await tester.pumpWidget(const SizedBox());
      model.select(null);
    }
  });

  testWidgets('fits with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await open(tester);
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Timeline'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connecting a phone is the next step while there is none', (
    tester,
  ) async {
    Map<String, dynamic> pairing() => {
      't': 'pairing',
      'isOpen': true,
      'isLocked': false,
      'expiresAt': DateTime.now().millisecondsSinceEpoch + 600000,
      'code': 'AAAA-BBBB',
      'addresses': ['192.168.1.5:9394'],
      'qr': ['101', '010', '101'],
      'known': [
        {'id': 'k1', 'name': 'My phone', 'isConnected': false},
      ],
    };
    for (final size in const [Size(1440, 900), Size(390, 820)]) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      backend
        ..onConnection(true)
        ..receive({'t': 'sources', 'items': <Object>[]})
        ..receive(pairing());
      await tester.pumpWidget(ViewerApp(model));
      await tester.pump();
      expect(find.text('Connect a phone'), findsOneWidget);
      expect(find.text('AAAA-BBBB'), findsOneWidget);
      expect(find.text('No phone yet'), findsOneWidget);
      await tester.ensureVisible(find.text('Forget'));
      await tester.tap(find.text('Forget'));
      expect(backend.sent.last, {'t': 'forgetPhone', 'phone': 'k1'});
      expect(tester.takeException(), isNull);

      // The phone went away: the button is in the bar.
      backend.receive({
        't': 'sources',
        'items': [source('a', name: 'Phone A', isOnline: false)],
      });
      await tester.pump();
      expect(find.text('Offline'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Connect a phone'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('AAAA-BBBB'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('waiting requests stay visible in both views', (tester) async {
    await open(tester, size: const Size(600, 700));
    backend.receive({
      't': 'paused',
      'items': [
        for (var i = 0; i < 9; i++)
          {
            ...entry(0),
            'key': '$i',
            'isResponse': i.isOdd,
            'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
          },
      ],
    });
    await tester.pump();
    for (final view in ['Timeline', 'List']) {
      await tester.tap(find.text(view));
      await tester.pump();
      expect(find.text('9 requests wait for you'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edit').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Edit the request'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(backend.sent.last, {'t': 'hold', 'key': '0'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phones, domains, pins and "Show only" choose the list', (
    tester,
  ) async {
    await open(tester);
    expect(model.shown, hasLength(30));
    Finder item(String text) =>
        find.descendant(of: find.byType(Sidebar), matching: find.text(text));

    await tester.tap(item('Phone A'));
    expect(model.shown, hasLength(15));
    await tester.tap(item('Problems'));
    expect(model.shown, hasLength(7));
    await tester.tap(item('Changed'));
    await tester.pump();
    expect(find.text('Nothing here.'), findsOneWidget);
    await tester.tap(item('Everything'));

    // Both phones have this domain.
    await tester.tap(item('two.example'));
    expect(model.shown, hasLength(10));
    await tester.pump();
    await tester.tap(find.byTooltip('More for two.example'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin'));
    await tester.pumpAndSettle();
    expect(item('Pinned'), findsOneWidget);

    await tester.tap(find.byTooltip('More for two.example'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(model.shown, hasLength(20));
    expect(item('two.example'), findsNothing);
    await tester.tap(item('Hidden'));
    await tester.pump();
    await tester.tap(item('two.example'));
    expect(model.shown, hasLength(10));

    // The browser remembers it.
    final next = ViewerModel(backend);
    expect(next.hiddenHosts, {'two.example'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filters by text, method, status and operation', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'OTHER');
    await tester.pump(const Duration(milliseconds: 200));
    expect(model.shown, hasLength(10));
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('500 to 599, server problem'));
    await tester.pumpAndSettle();
    expect(model.shown, hasLength(2));
    expect(find.text('Filter (1)'), findsOneWidget);
    model.filter = const Filter(methods: {'POST'});
    expect(model.shown, hasLength(6));
    model.filter = const Filter(statuses: {5});
    expect(model.shown, hasLength(7));
    model.filter = const Filter(operations: {'GetUser'});
    expect(model.shown, hasLength(3));
    expect(model.operations, ['GetUser']);
    // New requests are filtered too.
    backend.receive({
      't': 'entries',
      'items': [entry(31), entry(32, operation: 'GetUser')],
    });
    expect(model.shown, hasLength(4));
    backend.receive({
      't': 'removed',
      'ids': [10, 20, 30, 32],
    });
    expect(model.shown, isEmpty);
    expect(model.operations, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paused list keeps new requests until it continues', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Pause'));
    backend.receive({
      't': 'entries',
      'items': [entry(30), entry(31), entry(32)],
    });
    await tester.pump();
    expect(model.shown, hasLength(30));
    await tester.tap(find.text('Continue (2 new)'));
    expect(model.shown, hasLength(32));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('new requests do not move the rows the person looks at', (
    tester,
  ) async {
    await open(tester, count: 500);
    final list = find.descendant(
      of: find.byType(RequestList),
      matching: find.byType(ListView),
    );
    tester.widget<ListView>(list).controller!.jumpTo(3005);
    await tester.pump();
    const visible = 'Load item 409';
    final before = tester.getTopLeft(row(visible));
    backend.receive({
      't': 'entries',
      'items': [for (var i = 501; i <= 550; i++) entry(i)],
    });
    await tester.pump();
    expect(tester.getTopLeft(row(visible)), before);

    // At the top the newest one comes into view.
    tester.widget<ListView>(list).controller!.jumpTo(0);
    backend.receive({
      't': 'entries',
      'items': [entry(551)],
    });
    await tester.pump();
    expect(row('Load item 551'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the phone is in the list only when there are several', (
    tester,
  ) async {
    await open(tester);
    expect(row('Phone A'), findsWidgets);
    backend.receive({
      't': 'sources',
      'items': [source('a', name: 'Phone A')],
    });
    await tester.pump();
    expect(row('Phone A'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('keyboard', () {
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('moves through the list and keeps the row in view', (
      tester,
    ) async {
      await open(tester, count: 200);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(model.selected!.id, 200);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(model.selected!.id, 199);
      for (var i = 0; i < 5; i++) {
        await press(tester, LogicalKeyboardKey.pageDown);
      }
      expect(model.selected!.id, 149);
      expect(row('/149'), findsWidgets);
      await press(tester, LogicalKeyboardKey.end);
      expect(model.selected!.id, 1);
      expect(row('items/1'), findsWidgets);
      await press(tester, LogicalKeyboardKey.home);
      expect(model.selected!.id, 200);
      await press(tester, LogicalKeyboardKey.escape);
      expect(model.selected, isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('search, copy, pause and clear', (tester) async {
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
      await open(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.keyC);
      await tester.pump(const Duration(seconds: 5));
      expect(copied, startsWith("curl -X POST 'https://two.example/other/30"));

      await press(tester, LogicalKeyboardKey.keyP);
      expect(model.isListPaused, isTrue);
      await press(tester, LogicalKeyboardKey.keyP);

      // A letter in a text field is text.
      await press(tester, LogicalKeyboardKey.slash);
      copied = null;
      await press(tester, LogicalKeyboardKey.keyC);
      expect(copied, isNull);
      await press(tester, LogicalKeyboardKey.escape);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await press(tester, LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(backend.sent.last, {'t': 'clear'});
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the details show the result first, then one tab', (
    tester,
  ) async {
    await open(tester);
    backend.receive({
      't': 'entries',
      'items': [
        entry(31, duration: 2400, labels: ['Edited'], againOf: 30),
      ],
    });
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    final details = find.byType(DetailsPane);
    Finder text(String text) => find.descendant(
      of: details,
      matching: find.textContaining(text, findRichText: true),
    );
    expect(text('Load item 31'), findsOneWidget);
    expect(text('GET https://one.example/items/31?page=1'), findsOneWidget);
    expect(text('Edited by you'), findsOneWidget);
    expect(text('2.40 s'), findsOneWidget);
    // Readable: words for names, and the list closed.
    expect(text('Items'), findsOneWidget);
    expect(text('2 items'), findsOneWidget);
    expect(text('needle'), findsNothing);

    await tester.tap(text('Request'));
    await tester.pumpAndSettle();
    for (final words in ['Query', 'Page', 'Body', 'Ada']) {
      expect(text(words), findsOneWidget, reason: words);
    }
    await tester.tap(text('Headers'));
    await tester.pumpAndSettle();
    expect(text('content-type'), findsOneWidget);
    expect(text('x-response'), findsOneWidget);
    expect(text('yes'), findsOneWidget);
    expect(text('Raw'), findsNothing);

    await tester.tap(text('Response').first);
    await tester.pumpAndSettle();
    await tester.tap(text('Raw'));
    await tester.pumpAndSettle();
    expect(text('"items": ['), findsOneWidget);
    expect(text('"text": "needle"'), findsOneWidget);

    await tester.tap(text('Open the first one'));
    await tester.pumpAndSettle();
    expect(model.selected!.id, 30);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a very long address opens completely', (tester) async {
    await open(tester, size: const Size(390, 820));
    final address = 'https://one.example/${'long-' * 100}end';
    backend.receive({
      't': 'entries',
      'items': [entry(31, url: address)],
    });
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    // The list keeps its own height next to the details.
    expect(tester.getSize(find.byType(RequestList)).height, 236);
    final before = tester.getSize(find.byType(SelectableText)).height;
    await tester.tap(find.text('Show the whole address'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(SelectableText)).height,
      greaterThan(before * 2),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('search in details opens the tab with the match', (tester) async {
    await open(tester);
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, 'Search in details');
    expect(search, findsNothing);
    await tester.tap(find.byTooltip('Search in details'));
    await tester.pumpAndSettle();
    await tester.enterText(search, 'needle');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.text('Response (1)'), findsOneWidget);
    // It opened the closed list and the item around the match.
    expect(
      find.descendant(
        of: find.byType(BodyView),
        matching: find.textContaining('needle', findRichText: true),
      ),
      findsWidgets,
    );

    await tester.enterText(search, 'x response');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('Headers (1)'), findsOneWidget);
    expect(
      find.textContaining('x-response', findRichText: true),
      findsOneWidget,
    );

    // Esc closes the search, and the next one the details.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(model.selected, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sending again asks first, and Enter means no', (tester) async {
    await open(tester);
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    backend.sent.clear();

    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('POST https://two.example/other/30?page=1'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Send this request again?'), findsNothing);
    expect(backend.sent, isEmpty);

    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send again'));
    await tester.pumpAndSettle();
    expect(backend.sent.single, {
      't': 'send',
      'id': 30,
      'edits': <String, dynamic>{},
      'command': '1',
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only changed parts are sent, and bad JSON is refused', (
    tester,
  ) async {
    backend.parts['requests/30'] = [...FakeBackend.defaultParts]
      ..[2] = '{"query":"query GetUser { user }","variables":{"id":7}}'
      ..[3] = '{"id":7}';
    await open(tester);
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    backend.sent.clear();
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit and send'));
    await tester.pumpAndSettle();
    final variables = find.widgetWithText(TextField, 'Variables (JSON)');
    await tester.enterText(variables, '{"id":');
    await tester.tap(find.widgetWithText(FilledButton, 'Send again…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not valid JSON'), findsOneWidget);
    expect(backend.sent, isEmpty);

    await tester.enterText(variables, '{"id":12345678901234567890}');
    await tester.tap(find.widgetWithText(FilledButton, 'Send again…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send again'));
    await tester.pump();
    expect(backend.sent.single['edits'], {
      'graphqlRequestVars': '{"id":12345678901234567890}',
    });
    // The phone says no: the editor stays open with the reason.
    backend.receive({
      't': 'result',
      'command': backend.sent.single['command'],
      'error': 'Phone A is offline.',
    });
    await tester.pumpAndSettle();
    expect(find.text('Phone A is offline.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('says why a request can only be viewed', (tester) async {
    await open(tester);
    backend.receive({
      't': 'entries',
      'items': [entry(31, viewOnly: 'manual')],
    });
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('View only: the app added'), findsOneWidget);
    final button = find.ancestor(
      of: find.text('Send again'),
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);

    backend.receive({
      't': 'sources',
      'items': [source('a', name: 'Phone A', control: false)],
    });
    model.select(model.shown.firstWhere((entry) => entry.source == 'a'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Control from computer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('captured text is never anything but text', (tester) async {
    backend.parts['requests/30'] = [...FakeBackend.defaultParts]
      ..[5] = jsonEncode('<img src=x onerror=alert(1)><script>1</script>');
    await open(tester);
    model.select(model.shown.last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('<script>1</script>', findRichText: true),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('saving warns that the file may hold secrets', (tester) async {
    await open(tester);
    for (final (item, file) in [
      ('Save the list as HAR…', 'requests.har'),
      ('Save everything as a session…', 'session'),
    ]) {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
      expect(find.text('This file may contain secrets'), findsOneWidget);
      expect(backend.files, isEmpty);
      await tester.tap(find.text('Save file'));
      await tester.pumpAndSettle();
      expect(backend.files.keys, [file]);
      backend.files.clear();
    }
    await tester.pumpWidget(const SizedBox());
  });

  /// Answers the last command like the server and the phone would.
  Future<void> answer(
    WidgetTester tester, {
    String? error,
    Object? data,
  }) async {
    final command = backend.sent.last;
    if (error == null && command['t'] == 'rules') {
      final items = (command['items'] as List).cast<Map<String, dynamic>>();
      backend
        ..receive({
          't': 'sources',
          'items': [
            for (final (id, name) in [('a', 'Phone A'), ('b', 'Phone B')])
              {
                ...source(id, name: name),
                if (id == command['source'])
                  'activeRules': [
                    for (final rule in items)
                      if (rule['isOn'] == true) rule['id'],
                  ],
              },
          ],
        })
        ..receive({
          't': 'rules',
          'source': command['source'],
          'items': [
            for (final rule in items) {...rule}..remove('isOn'),
          ],
        });
    }
    backend.receive({
      't': 'result',
      'command': command['command'],
      'error': error,
      'data': data,
    });
    await tester.pumpAndSettle();
  }

  Future<void> change(WidgetTester tester, Entry entry, String what) async {
    model.select(entry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(what));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  group('changes', () {
    testWidgets('a response is faked from the request, and real again', (
      tester,
    ) async {
      await open(tester);
      final entry = model.shown.last;
      backend.parts['requests/${entry.id}'] = [
        '{"Authorization":"***"}',
        'null',
        'null',
        'null',
        '{"content-type":["application/json"],"Set-Cookie":["a"],'
            '"content-length":["9"],"x-a":["1"]}',
        '{"id":12345678901234567,"token":"***"}',
      ];
      await change(tester, entry, 'Fake the response');
      expect(find.text('Phone A: Fake the response'), findsOneWidget);
      expect(
        find.text('Fits 1 of the 15 requests from this phone so far.'),
        findsOneWidget,
      );
      expect(find.textContaining('hid some values'), findsOneWidget);
      await tester.enterText(field('Status'), '99');
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.textContaining('from 100 to 599'), findsOneWidget);
      expect(backend.sent, isEmpty);

      await tester.enterText(field('Status'), '503');
      await tester.enterText(
        field('After this many seconds (optional)'),
        '1.5',
      );
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      final message = backend.sent.single;
      expect(message['t'], 'rules');
      expect(message['source'], 'a');
      final rule = (message['items'] as List).single as Map<String, dynamic>;
      expect(rule['isOn'], isTrue);
      expect(rule['match'], {
        'method': entry.method,
        'address': entry.url,
        'operation': 'GetUser',
      });
      expect(rule['status'], 503);
      expect(rule['delay'], 1500);
      expect(rule['headers'], {
        'content-type': ['application/json'],
        'x-a': ['1'],
      });
      expect(
        rule['body'],
        '{\n  "id": 12345678901234567,\n  "token": "***"\n}',
      );
      await answer(tester);
      expect(find.byType(AlertDialog), findsNothing);

      // The banner stays in both views.
      final banner = find.textContaining('On Phone A: Faking');
      expect(banner, findsOneWidget);
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(find.text('Fake the response'), findsNothing);
      await tester.tap(find.text('Stop faking'));
      await tester.pump();
      expect((backend.sent.last['items'] as List).single['isOn'], isFalse);
      await answer(tester);
      expect(banner, findsNothing);

      // It is still there, so the same request does not make a second one.
      await change(tester, entry, 'Fake the response');
      expect(find.widgetWithText(TextField, '503'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      expect(backend.sent.last['items'], hasLength(1));
      await answer(tester, error: 'The phone says no.');
      expect(find.text('The phone says no.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('a redirect shows what the other server gets', (tester) async {
      await open(tester);
      final entry = model.shown.last;
      await change(tester, entry, 'Redirect to a server');
      expect(find.textContaining('left out'), findsWidgets);
      await tester.enterText(
        field('Server, with or without a path'),
        'http://10.0.0.2:8080',
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(backend.sent.single['t'], 'preview');
      expect(backend.sent.single['id'], entry.id);
      await answer(
        tester,
        data: {
          'address': 'http://10.0.0.2:8080/items/30',
          'headers': ['accept', 'x-app'],
          'removed': {
            'headers': ['Authorization'],
            'body': ['token', 'pin'],
            'query': ['token'],
          },
        },
      );
      expect(find.textContaining('accept, x-app.'), findsOneWidget);
      expect(find.text('token (body, query)'), findsOneWidget);
      await tester.ensureVisible(find.text('authorization (headers)'));
      await tester.tap(find.text('authorization (headers)'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(backend.sent.last['rule']['allowed'], ['authorization']);
      await answer(tester, error: 'Can not be checked.');
      expect(find.text('Can not be checked.'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      final rule = (backend.sent.last['items'] as List).single;
      expect(rule['to'], 'http://10.0.0.2:8080');
      expect(rule['allowed'], ['authorization']);
      expect(rule['allowUnchecked'], isFalse);
      await answer(tester);
      expect(find.textContaining('to http://10.0.0.2:8080.'), findsOneWidget);
    });

    testWidgets('are listed for each phone, with order and files', (
      tester,
    ) async {
      await open(tester);
      Future<void> openList() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Changes on Phone B…'));
        await tester.pumpAndSettle();
      }

      await openList();
      expect(find.textContaining('Nothing is changed'), findsOneWidget);
      Future<void> add(String type) async {
        await tester.tap(find.text('Add'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(type).last);
        await tester.pumpAndSettle();
      }

      await add('Slow down');
      expect(
        find.text('This is for every request of the app.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, '2'), findsOneWidget);
      await tester.enterText(
        field('How many of 100 requests fail, by chance (optional)'),
        '101',
      );
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.textContaining('from 0 to 100'), findsOneWidget);
      await tester.enterText(
        field('How many of 100 requests fail, by chance (optional)'),
        '20',
      );
      await tester.tap(find.text('Turn on'));
      await answer(tester);
      await add('Fake the response');
      await tester.enterText(field('Address'), 'https://one.example/items/*');
      await tester.pump();
      expect(
        find.text('Fits 10 of the 15 requests from this phone so far.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Turn on'));
      await answer(tester);

      List<Object?> types() => [
        for (final rule in backend.sent.last['items'] as List) rule['type'],
      ];
      expect(types(), ['fake', 'slow']);
      expect(backend.sent.last['source'], 'b');
      expect(find.text('Faking /items/*'), findsOneWidget);
      Future<void> choose(String rule, String action) async {
        await tester.tap(find.byTooltip('More for “$rule”'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pump();
        await answer(tester);
      }

      await choose('Faking /items/*', 'Move down');
      expect(types(), ['slow', 'fake']);
      await tester.tap(find.byType(Switch).first);
      await answer(tester);
      expect(backend.sent.last['items'][0]['isOn'], isFalse);
      expect(backend.sent.last['items'][1]['isOn'], isTrue);

      await tester.tap(find.byTooltip('Files'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save to a file…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('may contain secrets'), findsOneWidget);
      await tester.tap(find.text('Save file'));
      await tester.pumpAndSettle();
      final file = backend.files['changes.json']!;
      expect(file, isNot(contains('isOn')));

      await choose('Slowing down all requests', 'Remove');
      expect(types(), ['fake']);

      Future<void> load() async {
        await tester.tap(find.byTooltip('Files'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Load from a file…'));
        await tester.pumpAndSettle();
      }

      backend.chosenFile = '{"other":1}';
      await load();
      expect(find.textContaining('not a file with rules'), findsOneWidget);
      backend.chosenFile = file;
      await load();
      await answer(tester);
      expect(types(), ['fake', 'slow', 'fake']);
      expect(
        [for (final rule in backend.sent.last['items'] as List) rule['isOn']],
        [true, false, false],
      );
      expect({
        for (final rule in backend.sent.last['items'] as List) rule['id'],
      }, hasLength(3));
      await tester.tap(find.text('Turn all off'));
      await answer(tester);
      expect(
        [for (final rule in backend.sent.last['items'] as List) rule['isOn']],
        [false, false, false],
      );
      expect(find.textContaining('On Phone B:'), findsNothing);
    });

    testWidgets('need a phone that allows them', (tester) async {
      await open(tester);
      backend.receive({
        't': 'sources',
        'items': [source('a', name: 'Phone A', control: false)],
      });
      model.select(model.shown.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      for (final title in [
        'Edit and send',
        'Fake the response',
        'Redirect to a server',
        'Slow down',
      ]) {
        final item = tester.widget<MenuItemButton>(
          find.widgetWithText(MenuItemButton, title),
        );
        expect(item.onPressed, isNull, reason: title);
      }
      expect(
        find.textContaining('Turn on "Control from computer"'),
        findsOneWidget,
      );
    });

    testWidgets('that are on stay visible while the phone is offline', (
      tester,
    ) async {
      await open(tester);
      await change(tester, model.shown.last, 'Slow down');
      await tester.tap(find.text('Turn on'));
      await answer(tester);
      final rule = model.sources.first.rules.single;
      backend.receive({
        't': 'sources',
        'items': [
          {
            ...source('a', name: 'Phone A', isOnline: false),
            'activeRules': [rule.id],
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('turns this off after a minute'), findsOne);
      final off = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Turn off'),
      );
      expect(off.onPressed, isNull);
    });

    testWidgets('fit in every window, also with large text', (tester) async {
      for (final (size, scale) in const [
        (Size(1440, 900), 1.0),
        (Size(1024, 700), 1.5),
        (Size(390, 820), 1.0),
        (Size(320, 480), 1.0),
      ]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await open(tester, size: size);
        for (final type in RuleType.values) {
          await change(tester, model.shown.last, type.title);
          expect(tester.takeException(), isNull, reason: '$size $type');
          if (type == RuleType.redirect) {
            await tester.enterText(
              field('Server, with or without a path'),
              'http://10.0.0.2',
            );
            await tester.pump(const Duration(milliseconds: 400));
            await answer(
              tester,
              data: {
                'address': 'http://10.0.0.2/${'long' * 100}',
                'headers': ['x-a'],
                'removed': {
                  'headers': ['Authorization'],
                },
              },
            );
          }
          await tester.tap(find.text('Turn on'));
          await answer(tester);
          expect(tester.takeException(), isNull, reason: '$size $type');
        }
        showRules(
          tester.element(find.byType(DetailsPane)),
          model,
          model.sources.first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(Switch), findsNWidgets(3));
        expect(tester.takeException(), isNull, reason: '$size');
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        backend = FakeBackend();
        model = ViewerModel(backend);
      }
    });
  });

  testWidgets('two requests can be compared', (tester) async {
    for (final size in const [Size(1440, 900), Size(390, 820)]) {
      backend = FakeBackend();
      model = ViewerModel(backend);
      await open(tester, size: size);
      backend
        ..parts['requests/28'] = [
          ...FakeBackend.defaultParts.take(5),
          '{"b":2,"a":1}',
        ]
        ..parts['requests/27'] = [
          ...FakeBackend.defaultParts.take(5),
          '{"a":1,"b":3,"c":[1]}',
        ];
      await change(tester, model.entryWithId(28)!, 'Compare with another');
      expect(find.textContaining('Choose another request'), findsOneWidget);
      model.select(model.entryWithId(27));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      expect(find.text('Differences'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(find.text('c'), findsOneWidget);
      expect(find.text('a'), findsNothing);
      expect(find.textContaining('Not there'), findsOneWidget);
      expect(find.textContaining('The same in both: query'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Choose another request'), findsNothing);
      expect(model.comparing, isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('timeline', () {
    // Not when the file loads: the timeline shows one minute, and the tests
    // before these can take longer than that.
    late DateTime now;
    setUp(() => now = DateTime.now());

    Future<void> openTimeline(
      WidgetTester tester,
      List<Map<String, dynamic>> entries, {
      bool isOnline = true,
    }) async {
      tester.view
        ..physicalSize = const Size(1440, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      backend
        ..onConnection(true)
        ..receive({
          't': 'sources',
          'items': [source('a', name: 'Phone A', isOnline: isOnline)],
        })
        ..receive({'t': 'all', 'items': entries});
      await tester.pumpWidget(ViewerApp(model));
      await tester.tap(find.text('Timeline'));
      await tester.pump();
    }

    Map<String, dynamic> at(
      int id,
      int secondsAgo,
      String path, {
      int duration = 100,
      int status = 200,
    }) => entry(
      id,
      url: 'https://one.example/$path',
      sentAt: now.subtract(Duration(seconds: secondsAgo)),
      duration: duration,
      status: status,
    );

    Finder pill(String label) => find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label?.startsWith(label) ?? false),
    );

    testWidgets('has a row for each area and opens the same details', (
      tester,
    ) async {
      await openTimeline(tester, [
        at(1, 200, 'orders'),
        at(2, 40, 'orders', duration: 6000),
        at(3, 30, 'cakes/3', status: 500),
      ]);
      Finder text(String text) =>
          find.descendant(of: find.byType(Timeline), matching: find.text(text));
      expect(text('Orders'), findsOneWidget);
      expect(text('Cakes'), findsOneWidget);
      // A slow one is a bar in proportion to its time.
      final dot = tester.getSize(pill('Load cake 3, Server problem'));
      final bar = tester.getSize(pill('Load orders, Slow'));
      expect(dot.width, 14);
      expect(bar.width, greaterThan(100));
      expect(
        tester.getTopLeft(pill('Load orders, Slow')).dx,
        lessThan(tester.getTopLeft(pill('Load cake 3')).dx),
      );
      expect(text('Now'), findsOneWidget);

      await tester.tap(pill('Load cake 3'));
      await tester.pumpAndSettle();
      expect(model.selected!.id, 3);
      expect(find.byType(DetailsPane), findsOneWidget);

      // An older one is one step back, and "Now" returns.
      await tester.tap(text('‹ 1 earlier'));
      await tester.pumpAndSettle();
      expect(pill('Load orders, Worked'), findsOneWidget);
      expect(text('1 minute ago'), findsNothing);
      expect(text('2 later ›'), findsOneWidget);
      await tester.tap(text('Now'));
      await tester.pumpAndSettle();
      expect(text('1 minute ago'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('requests at the same moment can each be chosen', (
      tester,
    ) async {
      await openTimeline(tester, [
        for (var id = 1; id <= 3; id++)
          at(id, 20, 'cakes/$id', status: id == 2 ? 404 : 200),
      ]);
      await tester.tap(pill('3 requests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load cake 2, Not found'));
      await tester.pumpAndSettle();
      expect(model.selected!.id, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('works with the keyboard', (tester) async {
      await openTimeline(tester, [
        at(1, 50, 'orders'),
        at(2, 30, 'orders'),
        at(3, 28, 'cakes'),
        at(4, 5, 'cakes'),
        at(5, 4, 'orders'),
      ]);
      Future<int> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        return model.selected!.id;
      }

      expect(await press(LogicalKeyboardKey.arrowLeft), 5);
      expect(await press(LogicalKeyboardKey.arrowLeft), 2);
      expect(await press(LogicalKeyboardKey.arrowDown), 3);
      expect(await press(LogicalKeyboardKey.arrowRight), 4);
      expect(await press(LogicalKeyboardKey.arrowUp), 5);
      expect(await press(LogicalKeyboardKey.home), 1);
      expect(await press(LogicalKeyboardKey.end), 5);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('shows an opened session at its own time', (tester) async {
      await openTimeline(tester, [
        for (var id = 1; id <= 4; id++)
          entry(
            id,
            url: 'https://one.example/cakes/$id',
            sentAt: DateTime(2026, 1, 2, 10, id),
          ),
      ], isOnline: false);
      expect(pill('Load cake 4'), findsOneWidget);
      expect(find.text('Now'), findsNothing);
      expect(find.textContaining('10:04:0'), findsOneWidget);
      // Choosing an older one brings it into view.
      model.select(model.shown.first);
      await tester.pumpAndSettle();
      expect(pill('Load cake 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('search and the left side apply to it too', (tester) async {
      await openTimeline(tester, [
        at(1, 20, 'orders', status: 500),
        at(2, 20, 'cakes'),
      ]);
      await tester.tap(find.text('Problems'));
      await tester.pumpAndSettle();
      expect(find.text('Cakes'), findsNothing);
      expect(find.text('Orders'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a phone with a wrong clock is still at "Now"', (tester) async {
      await openTimeline(tester, []);
      backend.receive({
        't': 'entries',
        'items': [at(1, 3600, 'cakes'), at(2, 3599, 'orders')],
      });
      await tester.pump();
      expect(pill('Load cakes'), findsOneWidget);
      expect(pill('Load orders'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
