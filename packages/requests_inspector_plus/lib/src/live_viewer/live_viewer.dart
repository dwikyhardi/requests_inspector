import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart' show BaseOptions, Dio;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../enums/requests_methods.dart';
import '../request_details.dart';
import '../stopper_filter.dart';
import 'captured_request.dart';
import 'pairing_code.dart';
import 'rules.dart';
import 'unmask.dart';
import 'wire.dart';

enum LiveViewerStatus { off, connecting, connected, reconnecting }

/// Connecting failed. [message] can be shown to the person.
class LiveViewerException implements Exception {
  const LiveViewerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The connection to `requests_inspector_viewer` on a computer.
///
/// Get it from `InspectorController().liveViewer`. It does nothing until
/// [connect] or [connectWithLink] is called: no socket, timer or file access,
/// apart from restoring a pairing the person made earlier on this phone.
class LiveViewer extends ChangeNotifier {
  LiveViewer({
    required this.isAllowed,
    required void Function(RequestDetails details) onSentAgain,
    File? pairingFile,
    this.answerTimeout = const Duration(seconds: 60),
    this.editTimeout = const Duration(minutes: 5),
    this.maxQueueLength = 1000,
    this.ruleGracePeriod = const Duration(seconds: 60),
  }) : _onSentAgain = onSentAgain,
       _pairingFile = pairingFile {
    if (isAllowed && pairingFile != null) _restore(pairingFile);
  }

  static const defaultPort = 9394;
  static const protocolVersion = 1;

  /// The scheme of the link in the QR code. An app that registers it opens the
  /// connect screen when the code is scanned.
  static const linkScheme = 'requests-inspector';
  static const _maxUnacknowledgedBytes = 4 * 1024 * 1024;

  /// `false` in release builds, unless the app turned the viewer on in code.
  final bool isAllowed;

  /// How long a paused request waits before it continues unchanged.
  final Duration answerTimeout;

  /// The same, once somebody opened the editor on the computer.
  final Duration editTimeout;

  /// Requests kept for the computer while it can not be reached.
  final int maxQueueLength;

  /// How long the rules stay on while the computer can not be reached. Without
  /// this time, a request that should be faked would go to the real server
  /// every time the network is gone for a moment.
  final Duration ruleGracePeriod;

  final void Function(RequestDetails details) _onSentAgain;

  /// Remembers the pairing when the system stops the app in the background.
  final File? _pairingFile;

  late final _dio = Dio(
    BaseOptions(
      validateStatus: (_) => true,
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 60),
    ),
  )..interceptors.add(SendAgainRules(() => activeRules));

  LiveViewerStatus _status = LiveViewerStatus.off;
  String? _error;
  _Pairing? _pairing;
  WebSocket? _socket;
  Timer? _retryTimer;
  AppLifecycleListener? _lifecycle;
  int _failures = 0;
  bool _isDisposed = false;

  /// Changes with every start and stop, so that late answers are ignored.
  int _attempt = 0;

  final _queue = ListQueue<_Queued>();
  int _sentInQueue = 0;
  int _unacknowledgedBytes = 0;
  int _lastNumber = 0;
  int _droppedCount = 0;
  bool _isPumping = false;

  /// Identifies this start of the app, as the numbers restart with it.
  final String _appRun = _randomId();

  /// Requests the computer can ask to send again, by number.
  final _known = <int, WeakReference<RequestDetails>>{};
  final _againOf = Expando<int>();

  bool _allowsControl = false;
  _PauseSettings _pauseSettings = const _PauseSettings();
  final _paused = <int, _Paused<Object?>>{};
  int _lastPauseId = 0;

  List<Rule> _rules = const [];
  Timer? _rulesTimer;

  /// Set while the connection is lost. A date, because the system also stops
  /// the timers of an app in the background.
  DateTime? _rulesEnd;
  String? _rulesNotice;

  LiveViewerStatus get status => _status;

  bool get isConnected => _status == LiveViewerStatus.connected;

  /// The name of the paired computer.
  String? get computerName => _pairing?.computerName;

  /// Why the connection ended, if it did not end on this phone.
  String? get error => _error;

  /// Requests that wait until the computer can be reached again.
  int get waitingCount => _queue.length;

  /// Requests the computer will never get because [maxQueueLength] was reached.
  int get droppedCount => _droppedCount;

  /// Requests and responses that wait for an answer from the computer.
  int get pausedCount => _paused.length;

  /// Lets the computer pause, edit and repeat requests. Off for every new
  /// connection until the person turns it on.
  bool get allowsControl => _allowsControl;

  set allowsControl(bool value) {
    if (_allowsControl == value || _pairing == null) return;
    _allowsControl = value;
    if (!value) {
      _stopControl('control was turned off on the phone');
      _endRules(null);
    }
    _sendState();
    notifyListeners();
  }

  /// What the computer changes in the requests of this app, in order. The
  /// interceptor and the GraphQL link carry these out.
  List<Rule> get activeRules {
    if (_rulesEnd case final end? when !DateTime.now().isBefore(end)) {
      // Not now: a widget may be asking while it is built.
      scheduleMicrotask(_endRulesWhenLate);
      return const [];
    }
    return _rules;
  }

  /// Says why the rules ended, if that did not happen on this phone. Stays until
  /// [dismissRulesNotice] is called.
  String? get rulesNotice => _rulesNotice;

  void dismissRulesNotice() {
    if (_rulesNotice == null) return;
    _rulesNotice = null;
    notifyListeners();
  }

  /// Lets all requests go to the real server again.
  void turnOffRules() {
    _endRules(null);
    _sendState();
  }

  /// Pairs with the viewer at [address] (`192.168.1.5:9394`) using the [code]
  /// it shows. Throws a [LiveViewerException] when that fails.
  Future<void> connect({
    required String address,
    required String code,
    String? phoneName,
  }) async {
    if (kIsWeb) {
      throw const LiveViewerException(
        'A browser can not verify the computer, so web apps are not supported.',
      );
    }
    if (!isAllowed) {
      throw const LiveViewerException(
        'The live viewer is off in this build. See `liveViewer` of '
        'RequestsInspector.',
      );
    }
    final server = parseAddress(address);
    final PairingCode pairingCode;
    try {
      pairingCode = PairingCode.parse(code);
    } on FormatException catch (error) {
      throw LiveViewerException(error.message);
    }

    await disconnect();
    final attempt = ++_attempt;
    _setStatus(LiveViewerStatus.connecting);
    try {
      final pairing = await _pair(server, pairingCode, phoneName);
      if (attempt != _attempt) return;
      _pairing = pairing;
      _pairingFile
          ?.writeAsString(jsonEncode(pairing.toJson()))
          .then<void>((_) {}, onError: (_) {});
      _listenToLifecycle();
      await _open();
    } catch (error) {
      if (attempt != _attempt) return;
      _setStatus(LiveViewerStatus.off);
      rethrow;
    }
  }

  /// Like [connect], with the link inside the QR code of the viewer.
  ///
  /// Anyone can make such a link. When it comes from outside the app, such as a
  /// deep link, use `InspectorController().showLiveViewer(link: link)` instead,
  /// which lets the person decide.
  Future<void> connectWithLink(String link, {String? phoneName}) {
    final (:address, :code) = parseLink(link);
    return connect(address: address, code: code, phoneName: phoneName);
  }

  /// Ends the pairing and forgets everything that was not sent yet.
  Future<void> disconnect() async {
    final socket = _socket;
    if (socket != null) {
      socket.add(jsonEncode({'t': 'bye'}));
    }
    _forget(null);
    await socket?.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  static ({String address, String code}) parseLink(String link) {
    final uri = Uri.tryParse(link.trim());
    final code = uri?.queryParameters['code'];
    if (uri == null ||
        uri.scheme != linkScheme ||
        uri.host.isEmpty ||
        code == null) {
      throw const LiveViewerException('This is not a link from the viewer.');
    }
    return (
      address: '${uri.host}:${uri.hasPort ? uri.port : defaultPort}',
      code: code,
    );
  }

  @visibleForTesting
  static Uri parseAddress(String address) {
    final uri = Uri.tryParse('https://${address.trim()}');
    if (uri == null ||
        uri.host.isEmpty ||
        uri.path.length > 1 ||
        uri.userInfo.isNotEmpty) {
      throw const LiveViewerException(
        'Type the address as shown on the computer, such as '
        '192.168.1.5:$defaultPort.',
      );
    }
    return Uri(
      scheme: 'https',
      host: uri.host,
      port: address.trim().endsWith(':${uri.port}') ? uri.port : defaultPort,
    );
  }

  // Connection -------------------------------------------------------------

  /// A client that trusts only what [accepts] accepts.
  ///
  /// The app may have global [HttpOverrides] that trust every certificate, so
  /// they are bypassed.
  static HttpClient _client(bool Function(List<int> der) accepts) =>
      HttpOverrides.runWithHttpOverrides(
          () => HttpClient(context: SecurityContext(withTrustedRoots: false)),
          _NoOverrides(),
        )
        ..connectionTimeout = const Duration(seconds: 10)
        ..findProxy = ((_) => 'DIRECT')
        ..badCertificateCallback = ((certificate, host, port) =>
            accepts(certificate.der));

  Future<_Pairing> _pair(Uri server, PairingCode code, String? name) async {
    List<int>? certificate;
    var isOtherComputer = false;
    final client = _client((der) {
      isOtherComputer = !code.matchesCertificate(der);
      certificate = der;
      return !isOtherComputer;
    });
    try {
      return await () async {
        final request = await client.postUrl(server.resolve('/pair'));
        request.headers.contentType = ContentType.json;
        request.write(
          jsonEncode({
            'version': protocolVersion,
            'secret': code.secret,
            'name': name?.trim().isNotEmpty ?? false
                ? name!.trim()
                : Platform.operatingSystem,
            'platform': Platform.operatingSystem,
          }),
        );
        final response = await request.close();
        final answer = jsonDecode(await utf8.decodeStream(response)) as Map;
        if (response.statusCode != HttpStatus.ok) {
          throw LiveViewerException('${answer['message']}');
        }
        return _Pairing(
          server: server,
          certificate: certificate!,
          token: answer['token'] as String,
          computerName: answer['computer'] as String,
          pairedAt: DateTime.now(),
        );
      }().timeout(const Duration(seconds: 20));
    } on LiveViewerException {
      rethrow;
    } catch (_) {
      throw LiveViewerException(
        isOtherComputer
            ? 'The computer at ${server.authority} does not match this code. '
                  'Check the address and the code. If both are right, another '
                  'device may be answering in its place. Nothing was sent.'
            : 'Can not reach ${server.authority}. Check that both devices are on '
                  'the same network, that this app may use the local network, and '
                  'that no firewall blocks the viewer.',
      );
    } finally {
      client.close();
    }
  }

  Future<void> _open() async {
    final pairing = _pairing;
    if (pairing == null) return;
    final attempt = ++_attempt;
    _retryTimer?.cancel();
    var isOtherComputer = false;
    final client = _client((der) {
      isOtherComputer = !listEquals(der, pairing.certificate);
      return !isOtherComputer;
    });
    try {
      final socket = await WebSocket.connect(
        pairing.server.replace(scheme: 'wss', path: '/live').toString(),
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer ${pairing.token}',
          'x-app-run': _appRun,
        },
        // Compressing a large body takes longer than sending it.
        compression: CompressionOptions.compressionOff,
        customClient: client,
      ).timeout(const Duration(seconds: 15));
      if (attempt != _attempt) {
        unawaited(socket.close());
        return;
      }
      _socket = socket..pingInterval = const Duration(seconds: 5);
      _failures = 0;
      _sentInQueue = 0;
      _unacknowledgedBytes = 0;
      _endRulesWhenLate();
      _rulesEnd = null;
      _rulesTimer?.cancel();
      socket.listen(
        _onMessage,
        onError: (_) {},
        onDone: () => _onClosed(socket),
      );
      _setStatus(LiveViewerStatus.connected);
      _sendState();
      unawaited(_pump());
    } catch (error) {
      if (attempt != _attempt) return;
      if (isOtherComputer) {
        _forget(
          'The viewer on the computer was restarted. Connect again with '
          'the new code.',
        );
      } else if (error is WebSocketException &&
          error.httpStatusCode == HttpStatus.unauthorized) {
        _forget(
          'The computer no longer accepts this phone. Connect again with '
          'a new code.',
        );
      } else {
        _retryLater();
      }
    } finally {
      client.close();
    }
  }

  void _onClosed(WebSocket socket) {
    if (!identical(socket, _socket)) return;
    _socket = null;
    _releasePaused('the connection was lost');
    if (_rules.isNotEmpty) {
      _rulesEnd = DateTime.now().add(ruleGracePeriod);
      _rulesTimer = Timer(ruleGracePeriod, _endRulesWhenLate);
    }
    _retryLater();
  }

  void _retryLater() {
    _setStatus(LiveViewerStatus.reconnecting);
    final seconds = min(15, 1 << min(_failures++, 4));
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: seconds), _open);
  }

  void _listenToLifecycle() {
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        if (_status == LiveViewerStatus.reconnecting) _open();
      },
    );
  }

  void _forget(String? reason) {
    _attempt++;
    _retryTimer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    _pairing = null;
    final socket = _socket;
    _socket = null;
    socket?.close();
    _queue.clear();
    _sentInQueue = 0;
    _unacknowledgedBytes = 0;
    _droppedCount = 0;
    _lastNumber = 0;
    _failures = 0;
    _known.clear();
    _allowsControl = false;
    _stopControl('the phone disconnected');
    _endRules(reason);
    _pairingFile?.delete().then<void>((_) {}, onError: (_) {});
    _setStatus(LiveViewerStatus.off, error: reason);
  }

  Future<void> _restore(File file) async {
    try {
      final pairing = _Pairing.fromJson(
        jsonDecode(await file.readAsString()) as Map,
      );
      if (_pairing != null || _status != LiveViewerStatus.off || _isDisposed) {
        return;
      }
      // The viewer forgets its pairings when it closes, so an old one is of no
      // use.
      if (DateTime.now().difference(pairing.pairedAt) >
          const Duration(hours: 12)) {
        await file.delete();
        return;
      }
      _pairing = pairing;
      _listenToLifecycle();
      _setStatus(LiveViewerStatus.reconnecting);
      await _open();
    } catch (_) {
      // No pairing, or one that can not be read.
    }
  }

  void _setStatus(LiveViewerStatus status, {String? error}) {
    _status = status;
    _error = error;
    if (!_isDisposed) notifyListeners();
  }

  void _send(Map<String, dynamic> message) => _socket?.add(jsonEncode(message));

  void _sendState() => _send({
    't': 'state',
    'control': _allowsControl,
    'pause': _pauseSettings.toJson(),
    'rules': [for (final rule in activeRules) rule.id],
  });

  // Requests ---------------------------------------------------------------

  /// Queues a finished request for the computer.
  void capture(RequestDetails details) {
    if (_pairing == null) return;
    final number = ++_lastNumber;
    _known[number] = WeakReference(details);
    if (_known.length > 20000) _known.remove(_known.keys.first);
    _queue.add(_Queued(number, details));
    if (_queue.length > maxQueueLength) {
      _removeFirstQueued();
      _droppedCount++;
    }
    notifyListeners();
    unawaited(_pump());
  }

  void _removeFirstQueued() {
    final removed = _queue.removeFirst();
    if (_sentInQueue > 0) {
      _sentInQueue--;
      _unacknowledgedBytes -= removed.sentBytes;
    }
  }

  Future<void> _pump() async {
    if (_isPumping) return;
    _isPumping = true;
    try {
      while (_socket != null &&
          _sentInQueue < _queue.length &&
          _unacknowledgedBytes < _maxUnacknowledgedBytes) {
        final socket = _socket;
        final next = _queue.elementAt(_sentInQueue);
        Uint8List frame;
        try {
          frame = await encodeFrame({
            't': 'request',
            'number': next.number,
            'againOf': ?_againOf[next.details],
          }, next.details);
        } catch (error) {
          // A remote problem may never hurt the app: show it as the body.
          frame = await encodeFrame(
            {'t': 'request', 'number': next.number},
            RequestDetails(
              requestName: next.details.requestName,
              requestMethod: next.details.requestMethod,
              url: next.details.url,
              statusCode: next.details.statusCode,
              responseBody: '<could not be sent: ${error.runtimeType}>',
              sentTime: next.details.sentTime,
              receivedTime: next.details.receivedTime,
            ),
          );
        }
        // Give the app time to draw between two requests.
        await Future<void>.delayed(Duration.zero);
        // The connection or the queue may have changed in the meantime.
        if (!identical(socket, _socket) ||
            _sentInQueue >= _queue.length ||
            !identical(_queue.elementAt(_sentInQueue), next)) {
          continue;
        }
        socket!.add(frame);
        next.sentBytes = frame.length;
        _unacknowledgedBytes += frame.length;
        _sentInQueue++;
      }
    } finally {
      _isPumping = false;
    }
  }

  void _onReceived(int number) {
    while (_queue.isNotEmpty &&
        _sentInQueue > 0 &&
        _queue.first.number <= number) {
      _removeFirstQueued();
    }
    notifyListeners();
    unawaited(_pump());
  }

  // Messages from the computer ---------------------------------------------

  void _onMessage(dynamic data) {
    if (data is! String) return;
    try {
      final message = jsonDecode(data) as Map<String, dynamic>;
      switch (message['t']) {
        case 'received':
          _onReceived(message['number'] as int);
        case 'bye':
          _forget('The connection was ended on the computer.');
        case 'pause' when _allowsControl:
          _pauseSettings = _PauseSettings.fromJson(
            message['settings'] as Map<String, dynamic>,
          );
          _sendState();
        case 'hold':
          _paused[message['id']]?.restart(editTimeout);
        case 'resume':
          _onResume(message);
        case 'send':
          unawaited(_onSendAgain(message));
        case 'rules':
          _onRules(message);
        case 'preview':
          _onPreview(message);
      }
    } catch (_) {
      // A message this version does not understand.
    }
  }

  void _answer(Map<String, dynamic> message, {String? error, Object? data}) =>
      _send({
        't': 'result',
        'command': message['command'],
        'error': ?error,
        'data': ?data,
      });

  static const _controlIsOff = '"Control from computer" is off on the phone.';

  Future<void> _onSendAgain(Map<String, dynamic> message) async {
    final number = message['number'];
    if (!_allowsControl) return _answer(message, error: _controlIsOff);
    final shown = _known[number]?.target;
    if (shown == null) {
      return _answer(message, error: 'The phone no longer has this request.');
    }
    if (capturedExchanges[shown] == null) {
      return _answer(
        message,
        error: 'The app added this request itself, so it can only be viewed.',
      );
    }
    try {
      final result = await sendAgain(
        _dio,
        shown,
        edits: message['edits'] as Map<String, dynamic>? ?? const {},
      );
      _againOf[result] = number as int;
      _onSentAgain(result);
      _answer(message);
    } catch (error) {
      _answer(message, error: _describe(error));
    }
  }

  static String _describe(Object error) => switch (error) {
    SendAgainException(:final message) => message,
    MaskedValueException(:final message) => message,
    RuleException(:final message) => message,
    _ => 'The request could not be sent (${error.runtimeType}).',
  };

  // Rules ------------------------------------------------------------------

  /// Replaces all rules, or none when one of them can not be carried out.
  void _onRules(Map<String, dynamic> message) {
    if (!_allowsControl) return _answer(message, error: _controlIsOff);
    try {
      _rules = [
        for (final rule in message['items'] as List)
          Rule.fromJson(rule as Map<String, dynamic>),
      ];
    } on RuleException catch (error) {
      return _answer(message, error: error.message);
    } catch (_) {
      return _answer(message, error: 'The phone can not read this rule.');
    }
    _rulesNotice = null;
    _sendState();
    _answer(message);
    notifyListeners();
  }

  /// Tells what another server would get, with names but without values.
  void _onPreview(Map<String, dynamic> message) {
    if (!_allowsControl) return _answer(message, error: _controlIsOff);
    final shown = _known[message['number']]?.target;
    final request = shown == null ? null : capturedExchanges[shown]?.request;
    if (request == null) {
      return _answer(message, error: 'The phone no longer has this request.');
    }
    try {
      final rule = RedirectRule(message['rule'] as Map<String, dynamic>);
      _answer(message, data: rule.prepare(request).toJson());
    } catch (error) {
      _answer(
        message,
        error: error is RuleException
            ? error.message
            : 'The phone can not read this rule.',
      );
    }
  }

  void _endRulesWhenLate() {
    final end = _rulesEnd;
    if (end == null || DateTime.now().isBefore(end)) return;
    _endRules('The computer could not be reached.');
  }

  /// With a [reason], the phone shows that its requests are real again.
  void _endRules(String? reason) {
    _rulesTimer?.cancel();
    _rulesEnd = null;
    if (_rules.isEmpty) return;
    _rules = const [];
    if (reason != null) {
      _rulesNotice =
          '$reason Its rules are off now, so requests go to the real server '
          'again.';
    }
    if (!_isDisposed) notifyListeners();
  }

  // Stopper ----------------------------------------------------------------

  bool get pausesRequests => _canPause && _pauseSettings.requests;

  bool get pausesResponses => _canPause && _pauseSettings.responses;

  /// Whether the computer wants to see [shown] before it is sent.
  bool pausesRequest(RequestDetails shown) =>
      pausesRequests &&
      RequestStopperFilter(
        requestMethod: _pauseSettings.method,
        urlPattern: _pauseSettings.url,
      ).shouldStop(shown);

  /// Whether the computer wants to see [shown] before the app gets it.
  bool pausesResponse(RequestDetails shown) =>
      pausesResponses &&
      (_pauseSettings.status == null ||
          _pauseSettings.status == shown.statusCode) &&
      RequestStopperFilter(
        requestMethod: _pauseSettings.method,
        urlPattern: _pauseSettings.url,
      ).shouldStop(shown);

  bool get _canPause => _socket != null && _allowsControl;

  /// Waits for the computer. The result is what [apply] made of the edits, or
  /// `null` to continue unchanged: nobody answered in time, the connection was
  /// lost, or the person changed nothing.
  Future<T?> pause<T>({
    required bool isResponse,
    required RequestDetails shown,
    required T Function(Map<String, dynamic> edits) apply,
  }) async {
    final id = ++_lastPauseId;
    final paused = _Paused<T>(apply);
    _paused[id] = paused;
    paused
      ..onTimeout = (() => _release(id, 'nobody answered in time'))
      ..restart(answerTimeout);
    notifyListeners();
    unawaited(() async {
      try {
        final socket = _socket;
        final frame = await encodeFrame({
          't': 'paused',
          'id': id,
          'isResponse': isResponse,
          'expiresIn': answerTimeout.inMilliseconds,
        }, shown);
        if (_paused.containsKey(id) && identical(socket, _socket)) {
          socket?.add(frame);
        }
      } catch (_) {
        _release(id, 'it could not be shown');
      }
    }());
    return paused.completer.future;
  }

  void _onResume(Map<String, dynamic> message) {
    final id = message['id'];
    final paused = _paused[id];
    if (paused == null) {
      return _answer(message, error: 'This request already continued.');
    }
    try {
      paused.complete(message['edits'] as Map<String, dynamic>? ?? const {});
    } catch (error) {
      return _answer(message, error: _describe(error));
    }
    _paused.remove(id);
    _answer(message);
    _send({'t': 'resumed', 'id': id});
    notifyListeners();
  }

  void _release(int id, String reason) {
    final paused = _paused.remove(id);
    if (paused == null) return;
    paused.complete(const {});
    _send({'t': 'resumed', 'id': id, 'reason': reason});
    if (!_isDisposed) notifyListeners();
  }

  void _releasePaused(String reason) {
    for (final id in _paused.keys.toList()) {
      _release(id, reason);
    }
  }

  void _stopControl(String reason) {
    _pauseSettings = const _PauseSettings();
    _releasePaused(reason);
  }

  static String _randomId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 8; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _attempt++;
    _retryTimer?.cancel();
    _lifecycle?.dispose();
    final socket = _socket;
    _socket = null;
    socket?.close();
    _pairing = null;
    _releasePaused('the app closed the inspector');
    _rulesTimer?.cancel();
    _dio.close(force: true);
    super.dispose();
  }
}

class _NoOverrides extends HttpOverrides {}

class _Queued {
  _Queued(this.number, this.details);

  final int number;
  final RequestDetails details;
  int sentBytes = 0;
}

class _Pairing {
  _Pairing({
    required this.server,
    required this.certificate,
    required this.token,
    required this.computerName,
    required this.pairedAt,
  });

  factory _Pairing.fromJson(Map json) => _Pairing(
    server: Uri.parse(json['server'] as String),
    certificate: base64Decode(json['certificate'] as String),
    token: json['token'] as String,
    computerName: json['computerName'] as String,
    pairedAt: DateTime.parse(json['pairedAt'] as String),
  );

  final Uri server;
  final List<int> certificate;
  final String token;
  final String computerName;
  final DateTime pairedAt;

  Map<String, dynamic> toJson() => {
    'server': '$server',
    'certificate': base64Encode(certificate),
    'token': token,
    'computerName': computerName,
    'pairedAt': pairedAt.toIso8601String(),
  };
}

class _PauseSettings {
  const _PauseSettings({
    this.requests = false,
    this.responses = false,
    this.method,
    this.url,
    this.status,
  });

  factory _PauseSettings.fromJson(Map<String, dynamic> json) => _PauseSettings(
    requests: json['requests'] == true,
    responses: json['responses'] == true,
    method: RequestMethod.values.asNameMap()[json['method']],
    url: json['url'] as String?,
    status: json['status'] as int?,
  );

  final bool requests;
  final bool responses;
  final RequestMethod? method;
  final String? url;
  final int? status;

  Map<String, dynamic> toJson() => {
    'requests': requests,
    'responses': responses,
    'method': method?.name,
    'url': url,
    'status': status,
  };
}

class _Paused<T> {
  _Paused(this._apply);

  final T Function(Map<String, dynamic> edits) _apply;
  final completer = Completer<T?>();
  late final void Function() onTimeout;
  Timer? _timer;

  void restart(Duration timeout) {
    _timer?.cancel();
    _timer = Timer(timeout, onTimeout);
  }

  /// Throws when the edits can not be used; the request then stays paused.
  void complete(Map<String, dynamic> edits) {
    final result = edits.isEmpty ? null : _apply(edits);
    _timer?.cancel();
    completer.complete(result);
  }
}
