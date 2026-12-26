import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import '../helpers/graphql_helper.dart';
import '../helpers/masked_names.dart';
import '../helpers/sensitive_data_masker.dart';
import 'captured_request.dart';
import 'rule_match.dart';
import 'wire.dart';

/// Rules change what happens to a request. The computer makes them, the phone
/// carries them out, for requests of the interceptor and the GraphQL link.
///
/// A request goes through these steps:
///
/// 1. Pause and edit. The rules see the request as it was changed.
/// 2. The first [FakeRule] or [RedirectRule] that matches answers it. Without
///    one it goes to the real server.
/// 3. The first [SlowRule] that matches slows that answer down, or lets it fail.
/// 4. Pause and edit of the response.
sealed class Rule {
  Rule(Map<String, dynamic> json)
    : id = json['id'] as String,
      match = RuleMatch(json['match'] as Map<String, dynamic>? ?? const {});

  /// Throws when [json] is not a rule this version can carry out, so that
  /// nobody believes that it works.
  factory Rule.fromJson(Map<String, dynamic> json) => switch (json['type']) {
    'fake' => FakeRule(json),
    'redirect' => RedirectRule(json),
    'slow' => SlowRule(json),
    _ => throw const RuleException(
      'The app does not know this kind of rule. Update requests_inspector_plus.',
    ),
  };

  final String id;
  final RuleMatch match;

  /// What the list shows on a request this rule changed.
  String get label;

  bool matches(CapturedRequest request) => match.matches(
    method: request.method,
    url: request.url,
    query: match.address?.contains('?') ?? false ? request.maskedQuery : '',
    operation: match.operation == null && !match.unnamedGraphQL
        ? null
        : _operationOf(request),
  );

  static String? _operationOf(CapturedRequest request) {
    final graphql = GraphQLHelper.parse(request.body);
    return graphql == null ? null : graphql.operationName ?? '';
  }
}

/// A rule that takes the place of the real server.
sealed class AnswerRule extends Rule {
  AnswerRule(super.json);

  /// Completes or throws like Dio itself, with [options] as the request.
  /// [request] is the same request, for what it hides.
  Future<Response<dynamic>> answer(
    RequestOptions options,
    CapturedRequest request,
  );
}

class RuleException implements Exception {
  const RuleException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Answers on the phone. Nothing is sent to any server.
class FakeRule extends AnswerRule {
  FakeRule(super.json)
    : status = json['status'] as int,
      body = json['body'] as String? ?? '',
      delay = Duration(milliseconds: json['delay'] as int? ?? 0),
      headers = {
        for (final MapEntry(:key, :value)
            in (json['headers'] as Map<String, dynamic>? ?? const {}).entries)
          // These describe the body as another server sent it.
          if (!const {
            'content-length',
            'content-encoding',
            'transfer-encoding',
          }.contains(key.toLowerCase()))
            key.toLowerCase(): value is List
                ? [for (final item in value) '$item']
                : ['$value'],
      } {
    if (status < 100 || status > 599) {
      throw const RuleException('The status must be between 100 and 599.');
    }
  }

  final int status;
  final Map<String, List<String>> headers;
  final String body;
  final Duration delay;

  @override
  String get label => 'Faked';

  @override
  Future<Response<dynamic>> answer(
    RequestOptions options,
    CapturedRequest request,
  ) =>
      // Dio does the rest as for a real answer: decoding, `validateStatus`, the
      // type of the response and cancelling.
      (Dio()..httpClientAdapter = _FakeAdapter(this)).fetch<dynamic>(options);
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._rule);

  final FakeRule _rule;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await _wait(_rule.delay, options);
    return ResponseBody.fromString(
      _rule.body,
      _rule.status,
      headers: {
        for (final MapEntry(:key, :value) in _rule.headers.entries)
          key: [...value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Sends a request to another server, without its secrets.
///
/// shortcut: uses its own connection, so the certificates, proxy settings and
/// transformer of the app's Dio do not apply; pass them on when somebody needs
/// them.
class RedirectRule extends AnswerRule {
  RedirectRule(super.json)
    : to = _server(json['to']),
      removePrefix = json['removePrefix'] as String? ?? '',
      allowed = {
        for (final name in json['allowed'] as List? ?? const [])
          '$name'.toLowerCase(),
      },
      allowUnchecked = json['allowUnchecked'] == true;

  /// The other server, with an optional path that goes before the original one.
  final Uri to;

  /// The start of the original path that is left out.
  final String removePrefix;

  /// Hidden fields the person allowed for this rule.
  final Set<String> allowed;

  /// Also send files and bodies in which no fields can be found.
  final bool allowUnchecked;

  static final _connection = HttpClientAdapter();

  @override
  String get label => 'Redirected to ${to.origin}';

  static Uri _server(Object? text) {
    final uri = Uri.tryParse('$text'.trim());
    if (uri == null ||
        !uri.isScheme('http') && !uri.isScheme('https') ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const RuleException(
        'The other server must be an address such as http://192.168.1.5:8080, '
        'with or without a path.',
      );
    }
    return uri;
  }

  /// What the other server gets instead of [request]. Throws a [RuleException]
  /// when the body may hold secrets that can not be found.
  RedirectedRequest prepare(CapturedRequest request) {
    final cleaner = _Cleaner(request.masker, allowed);
    final query = cleaner.query(request.query);
    final headers = cleaner.headers(request.headers);
    final body = cleaner.body(
      request.body,
      isForm: headers.entries.any(
        (header) =>
            header.key.toLowerCase() == Headers.contentTypeHeader &&
            '${header.value}'.contains(Headers.formUrlEncodedContentType),
      ),
      allowUnchecked: allowUnchecked,
    );
    return RedirectedRequest(
      address: Uri.parse(
        '${_address(Uri.parse(request.url).path)}'
        '${query.isEmpty ? '' : '?$query'}',
      ),
      headers: headers,
      body: body,
      removed: cleaner.removed,
    );
  }

  String _address(String path) {
    final prefix = removePrefix.endsWith('/')
        ? removePrefix.substring(0, removePrefix.length - 1)
        : removePrefix;
    if (prefix.isNotEmpty && (path == prefix || path.startsWith('$prefix/'))) {
      path = path.substring(prefix.length);
    }
    final base = '$to';
    return '${base.endsWith('/') ? base.substring(0, base.length - 1) : base}'
        '$path';
  }

  @override
  Future<Response<dynamic>> answer(
    RequestOptions options,
    CapturedRequest request,
  ) async {
    final RedirectedRequest sent;
    try {
      sent = prepare(request);
    } on RuleException catch (error) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: error.message,
      );
    }
    try {
      final response =
          await (Dio()
                ..httpClientAdapter = _RedirectAdapter(this, request.masker))
              .fetch<dynamic>(
                options.copyWith(
                  baseUrl: '',
                  path: '${sent.address}',
                  queryParameters: const {},
                  headers: sent.headers,
                )..data = sent.body,
              );
      return response..requestOptions = options;
    } on DioException catch (error) {
      error.response?.requestOptions = options;
      throw error.copyWith(requestOptions: options);
    }
  }
}

class RedirectedRequest {
  RedirectedRequest({
    required this.address,
    required this.headers,
    required this.body,
    required this.removed,
  });

  final Uri address;
  final Map<String, dynamic> headers;
  final dynamic body;

  /// The names of everything that was left out, by where it was.
  final Map<String, Set<String>> removed;

  /// For the person who makes the rule. Has names only, no values.
  Map<String, dynamic> toJson() => {
    'address': '${address.replace(query: '')}'.replaceFirst(RegExp(r'\?$'), ''),
    'headers': headers.keys.toList(),
    'removed': {
      for (final MapEntry(:key, :value) in removed.entries) key: value.toList(),
    },
  };
}

/// Follows redirects itself, because Dio would send every header along.
class _RedirectAdapter implements HttpClientAdapter {
  _RedirectAdapter(this._rule, this._masker);

  final RedirectRule _rule;
  final SensitiveDataMasker? _masker;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Future<ResponseBody> send(
      RequestOptions options, [
      Stream<Uint8List>? body,
    ]) => RedirectRule._connection.fetch(options, body, cancelFuture);

    var current = options.copyWith(followRedirects: false);
    var response = await send(current, requestStream);
    for (var count = 0; options.followRedirects; count++) {
      final location = _locationOf(response, current);
      if (location == null) break;
      if (count == options.maxRedirects) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'The other server redirected too many times.',
        );
      }
      await response.stream.listen(null).cancel();
      final next = current.copyWith(
        method: response.statusCode == 303 && current.method != 'HEAD'
            ? 'GET'
            : null,
        path: '$location',
        headers: location.origin == _rule.to.origin
            ? null
            // What was allowed, was allowed for the server of the rule only.
            : _Cleaner(_masker, const {}).headers(current.headers),
      );
      next
        ..data = null
        ..headers.removeWhere(
          (name, _) => name.toLowerCase() == Headers.contentTypeHeader,
        );
      current = next;
      response = await send(current);
    }
    return response;
  }

  /// Where to go next. Like the HTTP client of Dart, this never repeats a
  /// request that has a body.
  static Uri? _locationOf(ResponseBody response, RequestOptions request) {
    final isRead = const {'GET', 'HEAD'}.contains(request.method.toUpperCase());
    final isRedirect =
        response.statusCode == 303 ||
        isRead && const {301, 302, 307, 308}.contains(response.statusCode);
    final header = response.headers.entries
        .where((header) => header.key.toLowerCase() == 'location')
        .firstOrNull
        ?.value
        .firstOrNull;
    if (!isRedirect || header == null) return null;
    final location = request.uri.resolve(header);
    return location.isScheme('http') || location.isScheme('https')
        ? location
        : null;
  }

  @override
  void close({bool force = false}) {}
}

/// Takes secrets out of a request. Finds them by name, like the masker.
class _Cleaner {
  _Cleaner(SensitiveDataMasker? masker, this._allowed)
    : _names = {
        'authorization',
        'proxy-authorization',
        'cookie',
        ...SensitiveDataMasker.defaultMaskedKeys,
        ...?masker?.maskedKeys,
      };

  final Set<String> _names;
  final Set<String> _allowed;
  final removed = <String, Set<String>>{};

  /// Whether to leave [name] out.
  bool _isSecret(String name, String place) {
    final lower = name.toLowerCase();
    if (!_names.contains(lower)) return false;
    // Also noted when it is allowed, so that the person can change their mind.
    (removed[place] ??= {}).add(name);
    return !_allowed.contains(lower);
  }

  /// Like [_isSecret], also for a name such as `user[token]`.
  bool _hasSecret(String name, String place) =>
      nameParts(name).any((part) => _isSecret(part, place));

  Map<String, dynamic> headers(dynamic headers) => {
    if (headers is Map)
      for (final MapEntry(:key, :value) in headers.entries)
        if (!const {
              'host',
              Headers.contentLengthHeader,
            }.contains('$key'.toLowerCase()) &&
            !_isSecret('$key', 'headers'))
          '$key': _clean(value, 'headers'),
  };

  /// Works on the encoded text, so that the rest stays exactly the same.
  String query(String query, [String place = 'query']) => [
    for (final pair in query.split('&'))
      if (pair.isNotEmpty) ?_cleanPair(pair, place),
  ].join('&');

  String? _cleanPair(String pair, String place) {
    final [name, ...rest] = pair.split('=');
    if (_hasSecret(_decode(name), place)) return null;
    final value = _decode(rest.join('='));
    final cleaned = _clean(value, place);
    return cleaned == value
        ? pair
        : '$name=${Uri.encodeQueryComponent(cleaned)}';
  }

  static String _decode(String text) {
    try {
      return Uri.decodeQueryComponent(text);
    } catch (_) {
      return text;
    }
  }

  dynamic body(
    dynamic body, {
    required bool isForm,
    required bool allowUnchecked,
  }) {
    if (hasUpload(body)) {
      throw const RuleException(
        'A GraphQL request with files can not be redirected. Nothing was sent.',
      );
    }
    final isChecked = switch (body) {
      null => true,
      final String text => isForm || text.trim().isEmpty || _json(text) != null,
      final FormData data => data.files.isEmpty,
      List<int>() || Stream() => false,
      Map() || List() || num() || bool() => true,
      _ => switch (jsonDecode(encodeWire(body))) {
        final String text => _json(text) != null,
        _ => true,
      },
    };
    if (!isChecked && !allowUnchecked) {
      throw const RuleException(
        'This request was not redirected, because its body can not be checked '
        'for secrets. Nothing was sent. The rule can allow this.',
      );
    }
    return switch (body) {
      final String text when isForm => query(text, 'body'),
      final FormData data => _form(data),
      List<int>() || Stream() => body,
      _ => _clean(body, 'body'),
    };
  }

  FormData _form(FormData data) {
    final copy = data.clone();
    return copy
      ..fields.removeWhere((field) => _hasSecret(field.key, 'body'))
      ..fields.setAll(0, [
        for (final field in copy.fields)
          MapEntry(field.key, _clean(field.value, 'body') as String),
      ])
      ..files.removeWhere((file) => _hasSecret(file.key, 'body'));
  }

  dynamic _clean(dynamic value, String place) {
    if (value is Map) {
      return <String, dynamic>{
        for (final MapEntry(:key, :value) in value.entries)
          if (!_hasSecret('$key', place)) '$key': _clean(value, place),
      };
    }
    if (value is List) return [for (final item in value) _clean(item, place)];
    if (value is String) {
      final decoded = _json(value);
      if (decoded == null) return value;
      final before = jsonEncode(decoded);
      final after = jsonEncode(_clean(decoded, place));
      // Keeps the text as it was written when nothing was taken out.
      return before == after ? value : after;
    }
    if (value == null || value is num || value is bool) return value;
    // An object of the app: what it becomes as JSON is what counts.
    final json = jsonDecode(encodeWire(value));
    final cleaned = _clean(json, place);
    return json is String && cleaned == json ? value : cleaned;
  }

  static dynamic _json(String text) {
    final start = text.trimLeft();
    if (!start.startsWith('{') && !start.startsWith('[')) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

/// Makes the network look slow or broken. Only an approximation: it waits
/// before and after the real exchange and knows nothing about packets.
class SlowRule extends Rule {
  SlowRule(super.json)
    : delay = Duration(milliseconds: json['delay'] as int? ?? 0),
      kilobits = json['kilobits'] as int?,
      failures = json['failures'] as num? ?? 0,
      isOffline = json['offline'] == true {
    if (kilobits != null && kilobits! <= 0) {
      throw const RuleException('The speed must be more than 0.');
    }
  }

  /// Added before every answer.
  final Duration delay;

  /// The speed in kilobits per second, for what is sent and received.
  final int? kilobits;

  /// How many of 100 requests fail.
  final num failures;

  final bool isOffline;

  @override
  String get label => 'Slowed';

  static final _random = Random();

  Duration _timeFor(int bytes) => kilobits == null
      ? Duration.zero
      : Duration(microseconds: bytes * 8000 ~/ kilobits!);

  /// Waits before the request is sent. Throws when it has to fail.
  Future<void> before(RequestOptions options) async {
    if (isOffline) throw _fail(options, 'offline');
    final isFailing = _random.nextDouble() * 100 < failures;
    await _wait(delay + _timeFor(sizeOf(options.data)), options);
    if (isFailing) throw _fail(options, 'connection failed');
  }

  static DioException _fail(RequestOptions options, String what) {
    final reason = 'Simulated by the live viewer: $what';
    return DioException.connectionError(
      requestOptions: options,
      reason: reason,
      error: SocketException(reason),
    );
  }

  /// Waits as long as receiving [data] would take.
  Future<void> after(dynamic data, int? length) async {
    if (kilobits == null) return;
    if (data is ResponseBody) {
      data.stream = data.stream.asyncMap((chunk) async {
        await Future<void>.delayed(_timeFor(chunk.length));
        return chunk;
      });
    } else {
      await Future<void>.delayed(_timeFor(length ?? sizeOf(data)));
    }
  }

  static int sizeOf(dynamic data) => switch (data) {
    null || Stream() => 0,
    final FormData data => data.length,
    final List<int> data => data.length,
    _ => roughLength(data, 100 * 1024 * 1024),
  };
}

/// Waits without breaking the promises Dio made to the app: it can cancel, and
/// its time limit still counts.
Future<void> _wait(Duration time, RequestOptions options) async {
  if (time <= Duration.zero) return;
  final limit = options.receiveTimeout ?? Duration.zero;
  final isTooLong = limit > Duration.zero && time > limit;
  await Future<void>.delayed(isTooLong ? limit : time);
  if (options.cancelToken?.cancelError case final error?) throw error;
  if (isTooLong) {
    throw DioException.receiveTimeout(timeout: limit, requestOptions: options);
  }
}

/// The rules that apply to one request.
class MatchedRules {
  MatchedRules(Iterable<Rule> rules, this.request)
    : answer = rules
          .whereType<AnswerRule>()
          .where((rule) => rule.matches(request))
          .firstOrNull,
      slow = rules
          .whereType<SlowRule>()
          .where((rule) => rule.matches(request))
          .firstOrNull;

  final CapturedRequest request;
  final AnswerRule? answer;
  final SlowRule? slow;

  bool get isEmpty => answer == null && slow == null;

  List<String> get labels => [?answer?.label, ?slow?.label];
}

const _labelsKey = 'requestsInspectorLabels';
const _slowKey = 'requestsInspectorSlow';

/// Marks a request the computer changed, for the list on both sides.
extension RuleLabels on RequestOptions {
  List<String> get labels => extra[_labelsKey] as List<String>? ?? const [];

  void addLabels(Iterable<String> added) =>
      extra[_labelsKey] = {...labels, ...added}.toList();

  /// Apps often send the same options again, for example after a new login.
  void clearRuleMarks() {
    extra
      ..remove(_labelsKey)
      ..remove(_slowKey);
  }
}

/// Hands [options] to [handler], after what [rules] say. [capture] gives the
/// same request as the inspector knows it.
Future<void> applyRules(
  Iterable<Rule> rules,
  RequestOptions options,
  CapturedRequest Function() capture,
  RequestInterceptorHandler handler,
) async {
  final Response<dynamic> response;
  try {
    final request = capture();
    final matched = MatchedRules(rules, request);
    if (matched.isEmpty) return handler.next(options);
    options.addLabels(matched.labels);
    final slow = matched.slow;
    if (slow != null) {
      options.extra[_slowKey] = slow;
      await slow.before(options);
    }
    final answer = matched.answer;
    if (answer == null) return handler.next(options);
    response = await answer.answer(options, request);
  } on DioException catch (error) {
    return handler.reject(error, true);
  } catch (error, stackTrace) {
    // Never let it go on to the real server: a rule may have said otherwise.
    return handler.reject(
      DioException(
        requestOptions: options,
        error: error,
        stackTrace: stackTrace,
        message: 'A rule of the live viewer failed: $error',
      ),
      true,
    );
  }
  handler.resolve(response, true);
}

/// The waiting after the answer. Does nothing without a [SlowRule].
Future<void>? slowDown(Response<dynamic>? response) {
  final slow = response?.requestOptions.extra[_slowKey];
  if (slow is! SlowRule) return null;
  return slow.after(
    response!.data,
    int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? ''),
  );
}

const _requestKey = 'requestsInspectorRequest';

/// Lets the rules also apply to requests that are sent again.
class SendAgainRules extends Interceptor {
  SendAgainRules(this._rules);

  final Iterable<Rule> Function() _rules;

  static Map<String, dynamic> extraFor(CapturedRequest request) => {
    _requestKey: request,
  };

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final rules = _rules();
    final request = options.extra[_requestKey];
    if (rules.isEmpty || request is! CapturedRequest) {
      return handler.next(options);
    }
    unawaited(applyRules(rules, options, () => request, handler));
  }

  @override
  Future<void> onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) async {
    await slowDown(response);
    handler.next(response);
  }
}

/// Gives a GraphQL `HttpLink` the answer of a rule, so that it reads the answer
/// and reports errors as always.
class RuleClient extends http.BaseClient {
  RuleClient(this._rule, this._captured);

  /// Fails every request with [error].
  RuleClient.failing(DioException error)
    : _rule = null,
      _captured = null,
      _error = error;

  final AnswerRule? _rule;
  final CapturedRequest? _captured;
  DioException? _error;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      if (_error case final error?) throw error;
      final captured = request.method == 'GET'
          ? CapturedRequest(
              method: 'GET',
              url: '${request.url}'.split('?').first,
              query: request.url.query,
              headers: request.headers,
              masker: _captured!.masker,
            )
          : _captured!;
      final response = await _rule!.answer(
        RequestOptions(
          path: '${request.url}',
          method: request.method,
          headers: {...captured.headers as Map<String, dynamic>},
          data: _rule is FakeRule ? null : captured.body,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
          followRedirects: request.followRedirects,
          connectTimeout: const Duration(seconds: 30),
        ),
        captured,
      );
      final body = response.data as ResponseBody;
      return http.StreamedResponse(
        body.stream,
        body.statusCode,
        request: request,
        headers: {
          for (final MapEntry(:key, :value) in body.headers.entries)
            key: value.join(', '),
        },
      );
    } on DioException catch (error) {
      // The link and the app know this one from a real network.
      if (error.error case final SocketException error) throw error;
      throw http.ClientException(error.message ?? '$error', request.url);
    }
  }
}
