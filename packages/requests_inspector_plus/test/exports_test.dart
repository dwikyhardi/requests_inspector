import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show Headers;
import 'package:flutter_test/flutter_test.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';

void main() {
  RequestDetails post(
    dynamic body, {
    Map<String, dynamic>? headers,
    dynamic variables,
    dynamic response,
  }) => RequestDetails(
    requestMethod: RequestMethod.POST,
    url: 'https://a.example',
    headers: headers,
    requestBody: body,
    graphqlRequestVars: variables,
    responseBody: response,
  );

  /// The arguments between the address and the end.
  String curl(RequestDetails details) {
    final command = CurlCommandGenerator(details).generate();
    const start = "curl -X POST 'https://a.example' ", end = '-L -k ';
    expect(command, allOf(startsWith(start), endsWith(end)));
    return command.substring(start.length, command.length - end.length).trim();
  }

  Map<String, dynamic> har(RequestDetails details) =>
      (jsonDecode(const HarGenerator().generate(request: details))
              as Map)['log']
          as Map<String, dynamic>;
  Map<String, dynamic> entry(RequestDetails details) =>
      (har(details)['entries'] as List).single as Map<String, dynamic>;
  dynamic postData(RequestDetails details) =>
      entry(details)['request']['postData'];

  test('form fields are written as Dio sends them', () {
    for (final name in ['content-type', 'Content-Type', 'Content-type']) {
      final details = post(
        {
          'ids': [1, 2],
          'n': null,
          'm': {'k': 'v&w'},
          'at': DateTime.utc(2026),
        },
        headers: {name: Headers.formUrlEncodedContentType},
      );
      expect(
        curl(details),
        "-H '$name: application/x-www-form-urlencoded' --data-raw "
        "'ids=1&ids=2&n&m%5Bk%5D=v%26w&at=2026-01-01+00%3A00%3A00.000Z'",
      );
      expect(postData(details), {
        'mimeType': 'application/x-www-form-urlencoded',
        'params': [
          {'name': 'ids', 'value': '1'},
          {'name': 'ids', 'value': '2'},
          {'name': 'n', 'value': ''},
          {'name': 'm[k]', 'value': 'v&w'},
          {'name': 'at', 'value': '2026-01-01 00:00:00.000Z'},
        ],
      });
    }
  });

  test('a text body stays as it was sent', () {
    expect(curl(post('query=shoes&page=1')), "--data-raw 'query=shoes&page=1'");
  });

  test('a GraphQL document stays as it was when Dio sent it', () {
    const document = 'query Q { a }';
    final details = CapturedRequest(
      method: 'POST',
      url: 'https://a.example',
      headers: {'content-type': 'application/graphql'},
      body: document,
    ).show();
    expect(curl(details), endsWith("--data-raw '$document'"));
    expect(postData(details)['text'], document);
  });

  test('bytes are named, not written as text', () {
    for (final (body, file, size) in [
      (Uint8List.fromList([1, 2, 200]), '3-bytes-body.bin', 3),
      // What the computer gets for them.
      ('<binary data, 3 bytes>', '3-bytes-body.bin', 3),
      (const Stream<List<int>>.empty(), 'body.bin', -1),
      ('<stream>', 'body.bin', -1),
    ]) {
      final details = post(body);
      expect(curl(details), "--data-binary '@$file'");
      expect(postData(details), {
        'mimeType': 'application/octet-stream',
        'text': '',
        'comment': size < 0 ? '<stream>' : '<binary data, 3 bytes>',
      });
      expect(entry(details)['request']['bodySize'], size);
    }
    // Dio sends such a list as JSON.
    expect(curl(post([1, 2])), "--data-raw '[1,2]'");
    expect(postData(post([1, 2]))['text'], '[1,2]');
  });

  test('cURL has the headers that were sent', () {
    final details = post(
      'a',
      headers: {
        'Content-Length': 38,
        'X-Null': null,
        'X-Empty': '',
        'X-Blank': ' ',
        'X-A': 1,
      },
    );
    expect(
      curl(details),
      "-H 'X-Empty;' -H 'X-Blank;' -H 'X-A: 1' --data-raw 'a'",
    );
  });

  test('a HAR file of one request has the headers of its response', () {
    final details = CapturedRequest(method: 'GET', url: 'https://a.example')
        .show(
          responseHeaders: {
            'x-a': ['1', '2'],
          },
        );
    expect(entry(details)['response']['headers'], [
      {'name': 'x-a', 'value': '1, 2'},
    ]);
  });

  test('a HAR file has no post data without a body', () {
    expect(entry(post(null))['request'], isNot(contains('postData')));
  });

  test('a HAR file names this package', () {
    expect(har(post(null))['creator'], {
      'name': 'requests_inspector_plus',
      'version': '',
    });
  });

  test('a HAR file takes values that JSON does not have', () {
    final value = {1: DateTime.utc(2026), 'b': double.nan};
    const text = '{"1":"2026-01-01 00:00:00.000Z","b":"NaN"}';
    final details = post(value, response: value);
    expect(postData(details)['text'], text);
    expect(entry(details)['response']['content']['text'], text);
  });

  test('a GraphQL document and its variables are one body', () {
    const document = 'query Q { a }';
    const body =
        '{"operationName":"Q","variables":{"id":1},"query":"$document"}';
    final details = post(document, variables: {'id': 1});
    expect(curl(details), "--data-raw '$body'");
    expect(postData(details), {'mimeType': 'application/json', 'text': body});
  });
}
