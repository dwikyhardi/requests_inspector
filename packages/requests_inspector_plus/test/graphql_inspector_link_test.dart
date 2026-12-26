import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/curl_command_generator.dart';
import 'package:requests_inspector_plus/src/har_generator.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/live_viewer/frame.dart';
import 'package:requests_inspector_plus/src/live_viewer/rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GraphQLInspectorLink', () {
    late InspectorController inspectorController;

    setUp(() {
      inspectorController = InspectorController(
        enabled: true,
        showInspectorOn: ShowInspectorOn.LongPress,
      );
      inspectorController.clearAllRequests();
    });

    test(
      'logs failed HTTP GraphQL request when HttpLink throws HttpLinkServerException',
      () async {
        const errorMessage =
            'Cannot query field "oldPrice" on type "ProductVariantCustomFields".';
        final parsedResponse = Response(
          response: {
            'errors': [
              {'message': errorMessage},
            ],
          },
          errors: [GraphQLError(message: errorMessage)],
        );
        final failingLink = _FakeHttpLink(
          Stream.error(
            HttpLinkServerException(
              response: http.Response(
                jsonEncode(parsedResponse.response),
                400,
                headers: {'content-type': 'application/json'},
              ),
              parsedResponse: parsedResponse,
              statusCode: 400,
            ),
          ),
        );

        final inspectorLink = GraphQLInspectorLink(failingLink);
        final request = Request(
          operation: Operation(
            document: gql(r'''
              query products {
                products {
                  id
                }
              }
            '''),
            operationName: 'products',
          ),
          variables: const {
            'options': {
              'filter': {
                'facetValueId': {'eq': '1'},
              },
            },
          },
        );

        await expectLater(
          inspectorLink.request(request).toList(),
          throwsA(isA<HttpLinkServerException>()),
        );

        expect(inspectorController.requestsList, hasLength(1));

        final logged = inspectorController.requestsList.first;
        expect(logged.requestName, 'products');
        expect(logged.statusCode, 400);
        expect(logged.url, failingLink.uri.toString());
        expect(logged.requestMethod, RequestMethod.POST);
        expect(logged.graphqlRequestVars, request.variables);
        expect(logged.requestBody, contains('query products'));
        expect(logged.responseBody, parsedResponse.response);
      },
    );

    test('still logs successful HTTP GraphQL responses', () async {
      const responseBody = {
        'data': {
          'products': [
            {'id': '1'},
          ],
        },
      };
      final successLink = _FakeHttpLink(
        Stream.value(
          Response(
            data: const {
              'products': [
                {'id': '1'},
              ],
            },
            response: responseBody,
            context: Context().withEntry(
              HttpLinkResponseContext(
                statusCode: 200,
                headers: {'content-type': 'application/json'},
              ),
            ),
          ),
        ),
      );

      final inspectorLink = GraphQLInspectorLink(successLink);
      final request = Request(
        operation: Operation(
          document: gql('query products { products { id } }'),
          operationName: 'products',
        ),
      );

      final responses = await inspectorLink.request(request).toList();

      expect(responses, hasLength(1));
      expect(inspectorController.requestsList, hasLength(1));
      expect(inspectorController.requestsList.first.statusCode, 200);
      expect(inspectorController.requestsList.first.responseBody, responseBody);
    });

    test('with a masker hides secrets, and sends the real ones', () async {
      final sent = <http.Request>[];
      final link = GraphQLInspectorLink(
        HttpLink(
          'https://example.com/graphql?token=real-1&tenant=7',
          defaultHeaders: {'authorization': 'real-2'},
          httpClient: MockClient((request) async {
            sent.add(request);
            return http.Response(
              '{"data":{"token":"real-3","name":"ada"}}',
              200,
              headers: {'set-cookie': 'real-4'},
            );
          }),
        ),
        masker: SensitiveDataMasker(),
      );
      final responses = await link
          .request(
            Request(
              operation: Operation(document: gql('query me { me }')),
              variables: const {'password': 'real-5', 'page': 1},
            ),
          )
          .toList();

      final logged = inspectorController.requestsList.single;
      final forComputer = utf8.decode(await encodeFrame({}, logged));
      for (final shown in ['$logged', forComputer]) {
        expect(shown, isNot(contains('real-')));
        expect(shown, contains('ada'));
      }
      expect(logged.queryParameters, {'token': '***', 'tenant': '7'});
      expect(responses.single.data!['token'], 'real-3');
      expect('${sent.single.url}', contains('token=real-1&tenant=7'));
      expect(sent.single.headers['authorization'], 'real-2');
      expect(sent.single.body, contains('real-5'));

      // The rules of the computer see the query apart from the address.
      final rule = RedirectRule({
        'id': 'r1',
        'type': 'redirect',
        'to': 'https://two.example',
        'match': {'address': '*/graphql'},
      });
      final request = CapturedRequest.of(logged);
      expect(rule.matches(request), isTrue);
      final redirected = rule.prepare(request);
      expect('${redirected.address}', 'https://two.example/graphql?tenant=7');
      expect(redirected.removed['query'], {'token'});
    });

    test('exports the request that was sent, and how long it took', () async {
      final link = GraphQLInspectorLink(
        HttpLink(
          'https://example.com/graphql',
          defaultHeaders: {'authorization': 'Bearer 1', 'x-token': 'real'},
          httpClient: MockClient((_) async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            return http.Response(
              '{"data":{"a":1}}',
              200,
              headers: {'x-frame-options': 'SAMEORIGIN'},
            );
          }),
        ),
        masker: SensitiveDataMasker(maskedKeys: {'x-token'}),
      );
      await link
          .request(
            Request(
              operation: Operation(
                document: gql(r'query Q($id: ID!) { a(id: $id) }'),
              ),
              variables: const {'id': 7},
            ),
          )
          .toList();

      final logged = inspectorController.requestsList.single;
      expect(
        logged.receivedTime!.difference(logged.sentTime).inMilliseconds,
        greaterThanOrEqualTo(49),
      );

      final command = CurlCommandGenerator(logged).generate();
      expect(command, contains("-H 'authorization: Bearer 1'"));
      expect(command, contains("-H 'accept: */*'"));
      expect(command, contains("-H 'x-token: ***'"));
      expect(command, isNot(contains('x-frame-options')));
      expect(command, contains('"variables":{"id":7}'));

      final har = jsonDecode(const HarGenerator().generate(request: logged));
      final {'request': sent, 'response': received} =
          (har['log']['entries'] as List).single as Map;
      expect(sent['headers'], contains(equals({'name': 'x-token', 'value': '***'})));
      expect('${sent['headers']}', isNot(contains('x-frame-options')));
      expect(received['headers'], [
        {'name': 'x-frame-options', 'value': 'SAMEORIGIN'},
      ]);
      expect(sent['postData']['mimeType'], 'application/json');
      expect(jsonDecode(sent['postData']['text']), {
        'operationName': null,
        'variables': {'id': 7},
        'query': contains(r'query Q($id: ID!)'),
      });
    });

    test('with a masker hides secrets of a WebSocket too', () async {
      final link = GraphQLInspectorLink(
        _FixedWebSocketLink(
          Response(
            data: const {'token': 'real-1'},
            response: const {
              'data': {'token': 'real-1', 'name': 'ada'},
            },
          ),
        ),
        masker: SensitiveDataMasker(),
      );
      final responses = await link
          .request(
            Request(
              operation: Operation(document: gql('subscription me { me }')),
              variables: const {'password': 'real-2'},
            ),
          )
          .toList();
      final logged = '${inspectorController.requestsList.single}';
      expect(logged, isNot(contains('real-')));
      expect(logged, contains('ada'));
      expect(responses.single.data!['token'], 'real-1');
    });

    test('a masker that fails does not change the answer', () async {
      final reported = <Object>[];
      final report = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.exception);
      addTearDown(() => FlutterError.onError = report);
      Future<List<Response>> answers(Link link) => GraphQLInspectorLink(
            link,
            masker: SensitiveDataMasker(
              maskValueBuilder: (_, __) => throw StateError('masker'),
            ),
          )
              .request(
                Request(
                  operation: Operation(document: gql('query me { me }')),
                  variables: const {'password': 'real-1'},
                ),
              )
              .toList();
      HttpLink server(String body, int status) => HttpLink(
            'https://example.com/graphql',
            httpClient: MockClient((_) async => http.Response(body, status)),
          );

      expect(await answers(server('{"data":{"me":"ada"}}', 200)), hasLength(1));
      final socket = _FixedWebSocketLink(const Response(response: {}));
      expect(await answers(socket), hasLength(1));
      await expectLater(
        answers(server('{"data":null}', 500)),
        throwsA(isA<HttpLinkServerException>()),
      );
      await expectLater(
        answers(server('no JSON', 200)),
        throwsA(isA<HttpLinkParserException>()),
      );
      expect(reported, List.filled(4, isA<StateError>()));
    });
  });
}

class _FixedWebSocketLink extends WebSocketLink {
  _FixedWebSocketLink(this._response) : super('wss://example.com/graphql');

  final Response _response;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) =>
      Stream.value(_response);
}

class _FakeHttpLink extends HttpLink {
  _FakeHttpLink(this._responses) : super('https://example.com/graphql');

  final Stream<Response> _responses;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    return _responses;
  }
}
