import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../requests_inspector_plus.dart';
import 'helpers/graphql_helper.dart';
import 'live_viewer/captured_request.dart';
import 'live_viewer/rules.dart';
import 'live_viewer/unmask.dart';

/// Dio interceptor that feeds every request/response into the
/// [InspectorController] backing the inspector UI.
///
/// On top of the basic capture it offers two opt-in capabilities:
///
/// * **Runtime gating** — pass an [isEnabled] [ValueListenable] to toggle
///   capture on/off at runtime (e.g. a developer-options switch). While it is
///   `false` nothing is recorded and the request/response stoppers are skipped,
///   so the interceptor adds no overhead until it is turned on. When omitted,
///   capture is always on.
/// * **Sensitive-data masking** — pass a [SensitiveDataMasker] to redact secret
///   values (tokens, passwords, cookies, ...) from the headers, query
///   parameters, request body, GraphQL variables and response body **before**
///   they are stored for display. Masking is applied only to the logged copy;
///   the real outgoing request and the live response are never altered.
///
/// GraphQL POSTs are additionally labelled by their `operationName`, with the
/// variables surfaced in their own section (parity with the GraphQL link).
class RequestsInspectorInterceptor extends Interceptor {
  RequestsInspectorInterceptor({
    ValueListenable<bool>? isEnabled,
    SensitiveDataMasker? masker,
  })  : _isEnabled = isEnabled,
        _masker = masker;

  static const String _startTimeKey = 'startTime';

  /// Optional runtime toggle. When `null`, capture is always enabled.
  final ValueListenable<bool>? _isEnabled;

  /// Optional masker applied to the recorded (logged) data only.
  final SensitiveDataMasker? _masker;

  bool get _isCapturingEnabled => _isEnabled?.value ?? true;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    options.extra[_startTimeKey] = DateTime.now();
    options.clearRuleMarks();
    if (!_isCapturingEnabled) return super.onRequest(options, handler);

    final viewer = InspectorController().liveViewer;
    if (viewer.pausesRequests) {
      final next = await _pauseRequest(viewer, options);
      if (next != null) return _send(viewer, next, handler);
    }

    if (!InspectorController().requestStopperEnabled)
      return _send(viewer, options, handler);

    final requestDetails = _convertToRequestDetails(options);
    final newRequestDetails = await InspectorController().editRequest(
      requestDetails,
    );

    if (newRequestDetails == null) return _send(viewer, options, handler);

    final newOptions = _copyRequestToNewOptions(
      options,
      requestDetails,
      newRequestDetails,
    );
    return _send(viewer, newOptions, handler);
  }

  /// Lets [options] go on, or does what the rules of the computer say.
  Future<void> _send(
    LiveViewer viewer,
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final rules = viewer.activeRules;
    if (rules.isEmpty) return super.onRequest(options, handler);
    return applyRules(rules, options, () => _capture(options), handler);
  }

  @override
  Future<void> onResponse(
    Response response,
    ResponseInterceptorHandler handler,
  ) async {
    if (slowDown(response) case final wait?) await wait;
    final receivedTime = DateTime.now();
    await _guard(() async {
      await _letEdit(response);
      _recordResponse(response, receivedTime);
    });
    super.onResponse(response, handler);
  }

  /// Reports an error of [work], such as one of the masker. The app gets its
  /// answer all the same: before 5.10.0, Dio waits for ever after such an error.
  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'requests_inspector_plus',
        ),
      );
    }
  }

  /// Lets the person on the computer or on the phone change [response].
  Future<void> _letEdit(Response response) async {
    final viewer = InspectorController().liveViewer;
    final isPausedOnComputer = _isCapturingEnabled &&
        viewer.pausesResponses &&
        await _pauseResponse(viewer, response);

    if (!isPausedOnComputer &&
        _isCapturingEnabled &&
        InspectorController().responseStopperEnabled) {
      final (url, _) = _extractUrl(response.requestOptions);
      final oldResponseData = ResponseDetails(
        url: url,
        statusCode: response.statusCode ?? 0,
        headers: response.headers.map,
        responseBody: response.data,
      );

      final newResponseData = await InspectorController().editResponse(
        oldResponseData,
      );

      if (newResponseData != null) {
        response.data = newResponseData.responseBody;
        response.statusCode = newResponseData.statusCode;
        if (newResponseData.headers != null) {
          _replaceHeaders(response, newResponseData.headers);
        }
      }
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (slowDown(err.response) case final wait?) await wait;
    final receivedTime = DateTime.now();

    final response = err.response;
    var isFine = false;
    await _guard(() async {
      // Only what Dio made an error of. An error that the app made of a good
      // response was already shown by [onResponse].
      if (response != null &&
          err.type == DioExceptionType.badResponse &&
          !_isFine(response)) {
        final statusCode = response.statusCode;
        await _letEdit(response);
        isFine = _isFine(response);
        if (isFine) return _recordResponse(response, receivedTime);
        // A copy would lose the class of an error of the app.
        if (response.statusCode != statusCode &&
            err.runtimeType == DioException) {
          err = err.copyWith(
            message: DioException.badResponse(
              statusCode: response.statusCode ?? 0,
              requestOptions: err.requestOptions,
              response: response,
            ).message,
          );
        }
      }

      _record(
        options: err.requestOptions,
        statusCode: response?.statusCode ?? 0,
        responseHeaders: response?.headers.map,
        responseBody: response?.data ?? err.message,
        receivedTime: receivedTime,
      );
    });
    if (isFine) return handler.resolve(response!);
    super.onError(err, handler);
  }

  static bool _isFine(Response response) =>
      response.requestOptions.validateStatus(response.statusCode);

  void _recordResponse(Response response, DateTime receivedTime) => _record(
        options: response.requestOptions,
        statusCode: response.statusCode ?? 0,
        responseHeaders: response.headers.map,
        responseBody: response.data,
        receivedTime: receivedTime,
      );

  /// Builds and records a [RequestDetails] for a finished exchange, applying
  /// the optional masker to every logged field. Skipped entirely while capture
  /// is gated off.
  void _record({
    required RequestOptions options,
    required int statusCode,
    required Map<String, List<String>>? responseHeaders,
    required dynamic responseBody,
    required DateTime receivedTime,
  }) {
    if (!_isCapturingEnabled) return;

    InspectorController().addNewRequest(
      _capture(options).show(
        statusCode: statusCode,
        responseHeaders: responseHeaders,
        responseBody: responseBody,
        labels: options.labels,
        sentTime: options.extra[_startTimeKey] as DateTime? ?? DateTime.now(),
        receivedTime: receivedTime,
      ),
    );
  }

  CapturedRequest _capture(RequestOptions options) {
    final (url, queryParameters) = _extractUrl(options);
    return CapturedRequest(
      method: options.method,
      url: url,
      query: options.uri.query,
      queryParameters: queryParameters,
      headers: options.headers,
      body: options.data,
      masker: _masker,
    );
  }

  /// Changes only the parts named in [edits], so that everything else is sent
  /// exactly as the app made it.
  RequestOptions _edit(
    RequestOptions options,
    CapturedRequest edited,
    Map<String, dynamic> edits,
  ) {
    final next = options.copyWith(method: edited.method);
    if (edits.containsKey('url') || edits.containsKey('queryParameters')) {
      next.path = edited.address;
      next.queryParameters = {};
    }
    if (edits.containsKey('headers')) {
      next.headers = {...?(edited.headers as Map<String, dynamic>?)};
    }
    // Edited GraphQL variables are part of the body too.
    if (!identical(edited.body, options.data)) next.data = edited.body;
    _nameAddedBody(options, next);
    return next;
  }

  /// Dio names the type of a body before the interceptors of the app run, so not
  /// that of one that was added here. Like Dio, it does not guess for bytes.
  void _nameAddedBody(RequestOptions options, RequestOptions next) {
    if (options.data != null || next.data == null || next.data == '') return;
    if (next.data is List<int> || next.data is Stream) return;
    next.contentType ??= Headers.jsonContentType;
  }

  /// Returns the request to send once the computer had the chance to change
  /// it, or `null` when it did not ask to see this one.
  Future<RequestOptions?> _pauseRequest(
    LiveViewer viewer,
    RequestOptions options,
  ) async {
    try {
      final request = _capture(options);
      final shown = request.show();
      if (!viewer.pausesRequest(shown)) return null;
      final edited = await viewer.pause(
        isResponse: false,
        shown: shown,
        apply: (edits) => _edit(options, request.edited(shown, edits), edits),
      );
      final next = edited ?? options;
      if (edited != null) next.addLabels(['Edited']);
      next.extra[_startTimeKey] = DateTime.now();
      return next;
    } catch (_) {
      // Whatever goes wrong here, the app's own request has to go on.
      return null;
    }
  }

  /// Returns whether the computer had the chance to change [response].
  Future<bool> _pauseResponse(LiveViewer viewer, Response response) async {
    try {
      return await _showResponse(viewer, response);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _showResponse(LiveViewer viewer, Response response) async {
    final body = response.data;
    if (body is! Map && body is! List && body is! String) return false;

    final request = _capture(response.requestOptions);
    final headers = response.headers.map;
    final shown = request.show(
      statusCode: response.statusCode ?? 0,
      responseHeaders: headers,
      responseBody: body,
    );
    if (!viewer.pausesResponse(shown)) return false;

    final apply = await viewer.pause<void Function()>(
      isResponse: true,
      shown: shown,
      apply: (edits) {
        final statusCode = edits['statusCode'];
        final hasHeaders = edits.containsKey('responseHeaders');
        final hasBody = edits.containsKey('responseBody');
        if (statusCode != null && statusCode is! int) {
          throw const SendAgainException('The status must be a number.');
        }
        if (hasHeaders && edits['responseHeaders'] is! Map) {
          throw const SendAgainException('The headers must be a JSON object.');
        }
        if (hasBody) refuseBinary(body);
        final newHeaders = hasHeaders
            ? unmask(
                real: headers,
                shown: request.mask(headers),
                edited: edits['responseHeaders'],
                masker: _masker,
              )
            : null;
        final newBody = hasBody
            ? unmask(
                real: body,
                shown: shown.responseBody,
                edited: edits['responseBody'],
                masker: _masker,
              )
            : null;
        return () {
          response.requestOptions.addLabels(['Edited']);
          if (statusCode != null) response.statusCode = statusCode as int;
          if (hasHeaders) _replaceHeaders(response, newHeaders);
          if (hasBody) response.data = newBody;
        };
      },
    );
    apply?.call();
    return true;
  }

  void _replaceHeaders(Response response, dynamic headers) {
    // A copy, because [headers] can be the map that is cleared here.
    final next = headers is Map ? {...headers} : const {};
    response.headers.clear();
    next.forEach((key, value) {
      for (final item in value is List ? value : [value]) {
        response.headers.add(key.toString(), item.toString());
      }
    });
  }

  /// The address without its query, and the parameters as the app gave them.
  (String, Map<String, dynamic>) _extractUrl(RequestOptions options) {
    // Without the parameters, only the query inside the path is left.
    final path = options.copyWith(queryParameters: const {}).uri;
    return (
      options.uri.toString().split('?').first,
      {...queryParametersOf(path), ...options.queryParameters},
    );
  }

  RequestDetails _convertToRequestDetails(RequestOptions options) {
    final details = RequestDetails(
      requestMethod: requestMethodOf(options.method),
      url: options.uri.toString(),
      headers: options.headers,
      queryParameters: options.queryParameters,
      requestBody: options.data,
      graphqlRequestVars: GraphQLHelper.parse(options.data)?.variables,
    );
    // For the name of its method.
    capturedExchanges[details] = CapturedExchange(_capture(options));
    return details;
  }

  RequestOptions _copyRequestToNewOptions(
    RequestOptions options,
    RequestDetails shown,
    RequestDetails edited,
  ) {
    final isSameUrl = edited.url == shown.url;
    final next = options.copyWith(
      method: edited.requestMethod == shown.requestMethod
          ? options.method
          : edited.requestMethod.name,
      headers: edited.headers,
      queryParameters: isSameUrl ? edited.queryParameters : const {},
      data: edited.requestBody,
      path: isSameUrl ? options.path : _joinQuery(options, shown, edited),
      extra: {...options.extra, _startTimeKey: DateTime.now()},
    );
    _nameAddedBody(options, next);
    return next;
  }

  /// The Stopper shows the query twice: in the address and as parameters. This
  /// is the edited address with each parameter once. Where the two differ, the
  /// address is right, unless the parameters were edited too.
  String _joinQuery(
    RequestOptions options,
    RequestDetails shown,
    RequestDetails edited,
  ) {
    // Through [Uri], so that both sides are encoded the same way.
    List<String> pairs(String query) => Uri(query: query)
        .query
        .split('&')
        .where((pair) => pair.isNotEmpty)
        .toList();
    List<String> encoded(RequestDetails details) => pairs(
          Transformer.urlEncodeQueryMap(
            details.queryParameters as Map<String, dynamic>? ?? const {},
            options.listFormat,
          ),
        );
    String nameOf(String pair) => pair.split('=').first;

    final before = encoded(shown);
    final parameters = encoded(edited);
    final editedNames = listEquals(before, parameters)
        ? const <String>{}
        : {...before, ...parameters}.map(nameOf).toSet();

    final [address, ...query] = edited.url.split('?');
    final inAddress = pairs(query.join('?'))
        .where((pair) => !editedNames.contains(nameOf(pair)));
    final addressNames = inAddress.map(nameOf).toSet();
    final all = [
      ...inAddress,
      ...parameters.where((pair) => !addressNames.contains(nameOf(pair))),
    ];
    return all.isEmpty ? address : '$address?${all.join('&')}';
  }
}
