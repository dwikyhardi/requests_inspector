import 'dart:async';

import 'package:dio/dio.dart' show DioException, RequestOptions;
import 'package:gql/language.dart';
import 'package:graphql/client.dart';

import '../requests_inspector_plus.dart';
import 'live_viewer/captured_request.dart';
import 'live_viewer/rules.dart';

/// Wraps a GraphQL [Link] and mirrors each operation into [InspectorController].
///
/// [HttpLink] throws on HTTP errors (e.g. 400) instead of yielding a [Response],
/// so failures are logged in [catch] before the exception propagates.
///
/// Pass a [SensitiveDataMasker] as `masker` to hide secret headers, variables
/// and response values in the inspector and on the computer. The real request
/// and response stay as they are.
class GraphQLInspectorLink extends Link {
  GraphQLInspectorLink(this._link, {SensitiveDataMasker? masker})
      : _masker = masker;

  final Link _link;
  final SensitiveDataMasker? _masker;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    final link = _link;

    if (link is HttpLink) {
      return _handleHttpRequest(link, request, forward);
    } else if (link is WebSocketLink) {
      return _handleWebSocketRequest(link, request, forward);
    } else {
      return link.request(request, forward);
    }
  }

  /// Logs successful stream events and link-level failures for [HttpLink].
  Stream<Response> _handleHttpRequest(
    HttpLink link,
    Request request,
    NextLink? forward,
  ) async* {
    // Used when the link throws before any response is emitted.
    final requestHandlerStartedAt = DateTime.now();
    final rules = InspectorController().liveViewer.activeRules;
    final matched =
        rules.isEmpty ? null : MatchedRules(rules, _capture(request, link));
    final labels = matched?.labels ?? const <String>[];

    try {
      await for (final entry in (matched == null || matched.isEmpty
              ? link.request(request, forward)
              : _requestWithRules(matched, link, request, forward))
          // Per-event timestamp: when this response arrived on the stream.
          .map((event) => MapEntry(DateTime.now(), event))) {
        final responseReceivedAt = entry.key;
        final response = entry.value;

        _logHttpExchange(
          request: request,
          link: link,
          // What a rule did is only clear from the time the app waited.
          sentTime:
              labels.isEmpty ? responseReceivedAt : requestHandlerStartedAt,
          labels: labels,
          statusCode:
              response.context.entry<HttpLinkResponseContext>()?.statusCode ??
                  0,
          headers: response.context.entry<HttpLinkResponseContext>()?.headers,
          responseBody: response.response,
        );
        yield response;
      }
    } on HttpLinkServerException catch (exception) {
      _logHttpServerException(
        request: request,
        link: link,
        sentTime: requestHandlerStartedAt,
        labels: labels,
        exception: exception,
      );
      rethrow;
    } on ServerException catch (exception) {
      _logHttpServerException(
        request: request,
        link: link,
        sentTime: requestHandlerStartedAt,
        labels: labels,
        exception: exception,
      );
      rethrow;
    } on HttpLinkParserException catch (exception) {
      _logHttpParserException(
        request: request,
        link: link,
        sentTime: requestHandlerStartedAt,
        labels: labels,
        exception: exception,
      );
      rethrow;
    }
  }

  /// Like [link], after what the rules of the computer say.
  Stream<Response> _requestWithRules(
    MatchedRules rules,
    HttpLink link,
    Request request,
    NextLink? forward,
  ) async* {
    HttpLink answeredBy(RuleClient client) => HttpLink(
          link.uri.toString(),
          defaultHeaders: link.defaultHeaders,
          useGETForQueries: link.useGETForQueries,
          serializer: link.serializer,
          parser: link.parser,
          httpResponseDecoder: link.httpResponseDecoder,
          followRedirects: link.followRedirects,
          httpClient: client,
        );

    var answering = switch (rules.answer) {
      final rule? => answeredBy(RuleClient(rule, rules.request)),
      null => link,
    };
    final slow = rules.slow;
    if (slow != null) {
      try {
        await slow.before(
          RequestOptions(path: rules.request.url, data: rules.request.body),
        );
      } on DioException catch (error) {
        answering = answeredBy(RuleClient.failing(error));
      }
    }
    await for (final response in answering.request(request, forward)) {
      await slow?.after(response.response, null);
      yield response;
    }
  }

  Stream<Response> _handleWebSocketRequest(
    WebSocketLink link,
    Request request,
    NextLink? forward,
  ) async* {
    await for (final response in link.request(request, forward)) {
      InspectorController().addNewRequest(
        RequestDetails(
          requestName: request.operation.operationName ?? 'GraphQL',
          requestMethod: RequestMethod.WS,
          requestBody: printNode(request.operation.document)
              .replaceAll('\n', '')
              .replaceAll('__typename', ''),
          graphqlRequestVars: request.variables,
          url: link.url,
          responseBody: response.response,
          statusCode: 200,
        ),
        masker: _masker,
      );
      yield response;
    }
  }

  /// Maps [ServerException] (and [HttpLinkServerException]) to inspector fields.
  void _logHttpServerException({
    required Request request,
    required HttpLink link,
    required DateTime sentTime,
    required List<String> labels,
    required ServerException exception,
  }) {
    final httpException =
        exception is HttpLinkServerException ? exception : null;
    _logHttpExchange(
      request: request,
      link: link,
      sentTime: sentTime,
      labels: labels,
      statusCode:
          exception.statusCode ?? httpException?.response.statusCode ?? 0,
      headers: httpException?.response.headers,
      responseBody:
          exception.parsedResponse?.response ?? httpException?.response.body,
    );
  }

  /// Maps a response body parse failure to inspector fields.
  void _logHttpParserException({
    required Request request,
    required HttpLink link,
    required DateTime sentTime,
    required List<String> labels,
    required HttpLinkParserException exception,
  }) {
    _logHttpExchange(
      request: request,
      link: link,
      sentTime: sentTime,
      labels: labels,
      statusCode: exception.response.statusCode,
      headers: exception.response.headers,
      responseBody: exception.response.body,
    );
  }

  /// Writes one HTTP GraphQL exchange to the inspector list.
  void _logHttpExchange({
    required Request request,
    required HttpLink link,

    /// Start time shown in the inspector (stream arrival or handler start).
    required DateTime sentTime,
    required List<String> labels,
    required int statusCode,
    Map<String, String>? headers,
    dynamic responseBody,
  }) {
    InspectorController().addNewRequest(
      _capture(request, link).show(
        requestName: request.operation.operationName,
        statusCode: statusCode,
        responseHeaders: headers,
        responseBody: responseBody,
        sentTime: sentTime,
        receivedTime: DateTime.now(),
        labels: labels,
      ),
    );
  }

  CapturedRequest _capture(Request request, HttpLink link) => CapturedRequest(
        // shortcut: a link with `useGETForQueries` is sent again as POST, fix it
        // when a server turns out to accept only GET.
        method: 'POST',
        url: link.uri.toString().split('?').first,
        query: link.uri.query,
        queryParameters: queryParametersOf(link.uri),
        headers: {
          'content-type': 'application/json',
          'accept': '*/*',
          ...link.defaultHeaders,
          ...?request.context.entry<HttpLinkHeaders>()?.headers,
        },
        body: link.serializer.serializeRequest(request),
        masker: _masker,
        isGraphQLLink: true,
      );
}
