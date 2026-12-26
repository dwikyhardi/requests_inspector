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
import 'frame.dart';
import 'pairing_code.dart';
import 'rules.dart';
import 'unmask.dart';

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
    this.maxQueueBytes = 64 * 1024 * 1024,
    this.ruleGracePeriod = const Duration(seconds: 60),
    this.remembersControl = kDebugMode,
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

  /// Requests kept for the computer while it can not be reached, or while no
  /// page of the viewer is open there.
  final int maxQueueLength;

  /// About how large these may be together, counted as JSON. The oldest are
  /// dropped above it, but never the newest one.
  final int maxQueueBytes;

  /// How long the rules stay on while the computer can not be reached. Without
  /// this time, a request that should be faked would go to the real server
  /// every time the network is gone for a moment.
  final Duration ruleGracePeriod;

  /// Whether [allowsControl] stays on for the same computer after a restart of
  /// the app. Only in debug builds, so that a release build is never changed
  /// from a computer before the person allows it again.
  final bool remembersControl;

  final void Function(RequestDetails details) _onSentAgain;

  /// Remembers the computer when the app stops.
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

  /// The computer this phone paired with last, also while it is disconnected.
  _Pairing? _saved;

  /// The same while it is in use, or `null`: then nothing is kept or sent.
  _Pairing? _pairing;
  WebSocket? _socket;
  bool _isWaiting = false;

  /// Which start of the viewer this phone was connected to.
  Object? _viewerRun;
  Timer? _retryTimer;
  AppLifecycleListener? _lifecycle;
  int _failures = 0;
  bool _isDisposed = false;

  /// Changes with every start and stop, so that late answers are ignored.
  int _attempt = 0;

  final _queue = ListQueue<_Queued>();
  int _queuedBytes = 0;
  int _sentInQueue = 0;
  int _unacknowledgedBytes = 0;
  int _lastNumber = 0;

  /// The last number the computer has for certain.
  int _confirmedNumber = 0;
  int _droppedCount = 0;

  /// The numbers of requests that left the full queue after they were sent. Only
  /// when the connection ends first, the computer may not have them.
  final _droppedSent = <int>[];
  bool _isPumping = false;

  /// Changes whenever the numbers start again.
  String _appRun = _randomId();

  /// Requests the computer can ask to send again, by number.
  final _known = <int, WeakReference<RequestDetails>>{};
  final _againOf = Expando<int>();

  bool _allowsControl = false;
  _PauseSettings _pauseSettings = const _PauseSettings();

  /// Whether a page of the viewer is open, as the viewer says. Without one,
  /// nobody can answer a paused request, so it would only wait for
  /// [answerTimeout], and nobody looks at the copies, so they wait on the phone.
  /// `null` from a viewer too old to say: it gets copies, but nothing pauses.
  /// `false` until the viewer said hello.
  bool? _isWatched = false;

  /// Whether the viewer asks for a large body when somebody opens it, so that
  /// it can stay on the phone until then. Older viewers do not.
  bool _asksForBodies = false;

  /// Whether the viewer reads frames packed with zlib. Older viewers do not.
  bool _takesZlib = false;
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

  /// The name of the computer this phone paired with last, also after
  /// [disconnect].
  String? get computerName => _saved?.computerName;

  /// Its address, to fill in again.
  String? get savedAddress => _saved?.server.authority;

  /// How this phone is called there.
  String? get savedPhoneName => _saved?.phoneName;

  /// Whether [reconnect] can work, so no code is needed.
  bool get canReconnect => _saved?.token != null;

  /// The viewer on the computer was closed, or did not answer since the app
  /// started. The phone connects when it is there again.
  bool get isWaitingForViewer => _isWaiting;

  /// Why the connection ended, if it did not end on this phone, or that the
  /// computer could not be told to [forget] it.
  String? get error => _error;

  /// Requests that wait until the computer can be reached again, and a page of
  /// the viewer is open there.
  int get waitingCount => _queue.length;

  /// Requests the computer will never get because [maxQueueLength] or
  /// [maxQueueBytes] was reached.
  int get droppedCount => _droppedCount;

  /// Whether new requests go to the computer as they happen. Not while no page
  /// of the viewer is open there.
  bool get isSending => isConnected && _isWatched != false;

  /// Requests and responses that wait for an answer from the computer.
  int get pausedCount => _paused.length;

  /// Lets the computer pause, edit and repeat requests. Off for every new
  /// connection until the person turns it on. With [remembersControl] it is on
  /// again after a restart of the app, until it is turned off, the phone
  /// disconnects or forgets the computer.
  bool get allowsControl => _allowsControl;

  set allowsControl(bool value) {
    if (_allowsControl == value || _pairing == null) return;
    _allowsControl = value;
    _rememberControl();
    if (!value) _endControl('control was turned off on the phone', null);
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

    final previous = _saved;
    await disconnect();
    final attempt = ++_attempt;
    _setStatus(LiveViewerStatus.connecting);
    try {
      final pairing = await _pair(server, pairingCode, phoneName, previous);
      if (attempt != _attempt) return;
      _save(_pairing = pairing);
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

  /// Connects to the computer this phone paired with last, without a code. With
  /// a new [address] when the computer has another one now, and a new
  /// [phoneName]. Throws a [LiveViewerException] when that fails.
  Future<void> reconnect({String? address, String? phoneName}) async {
    final saved = _saved;
    if (saved?.token == null) {
      throw const LiveViewerException('Type the code the computer shows.');
    }
    final pairing = saved!.copyWith(
      server: address == null ? null : parseAddress(address),
      phoneName: phoneName?.trim(),
      connects: true,
    );
    await disconnect();
    _setStatus(LiveViewerStatus.connecting);
    _pairing = pairing;
    _listenToLifecycle();
    await _open(isFirst: true);
  }

  /// Ends the connection and drops everything that was not sent yet. The phone
  /// remembers the computer, for [reconnect].
  Future<void> disconnect() => _leave('bye');

  /// Like [disconnect], and both sides forget each other. When the computer can
  /// not be reached, only this phone does, and [error] says so.
  Future<void> forget() async {
    final saved = _saved;
    final isConnected = _socket != null;
    _saved = null;
    _pairingFile?.delete().ignore();
    await _leave('forget');
    if (!isConnected && saved?.token != null) await _forgetThere(saved!);
  }

  /// Connects once more, only to say it.
  Future<void> _forgetThere(_Pairing pairing) async {
    final attempt = _attempt;
    final client = _client((der) => listEquals(der, pairing.certificate));
    try {
      final socket = await _openSocket(
        pairing,
        client,
      ).timeout(const Duration(seconds: 5));
      socket
        ..listen((_) {}, onError: (_) {})
        ..add(jsonEncode({'t': 'forget'}));
      return await socket.close().timeout(const Duration(seconds: 2));
    } catch (error) {
      if (_isRefused(error, HttpStatus.unauthorized)) return;
    } finally {
      client.close(force: true);
    }
    if (attempt != _attempt) return;
    final name = pairing.computerName;
    _setStatus(
      LiveViewerStatus.off,
      error:
          'This phone forgot $name, but could not reach it. $name still lists '
          'this phone until you choose "Forget" there.',
    );
  }

  Future<void> _leave(String message) async {
    final socket = _socket;
    _send({'t': message});
    _stop(null);
    if (_saved case final saved? when saved.connects) {
      _save(saved.copyWith(connects: false));
    }
    await socket?.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// Saves [pairing] with [allowsControl] as it is now.
  void _save(_Pairing pairing) {
    _saved = pairing = pairing.copyWith(
      control: remembersControl && _allowsControl,
    );
    try {
      // At once: an older state may never be written after a newer one.
      _pairingFile?.writeAsStringSync(jsonEncode(pairing.toJson()));
    } on FileSystemException {
      // The phone then needs a code after a restart of the app.
    }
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
    // Not https, which has a port of its own.
    final uri = Uri.tryParse('$linkScheme://${address.trim()}');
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
      port: uri.hasPort ? uri.port : defaultPort,
    );
  }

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

  Future<_Pairing> _pair(
    Uri server,
    PairingCode code,
    String? name,
    _Pairing? previous,
  ) async {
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
            // Only for the computer that made it.
            if (previous != null &&
                code.matchesCertificate(previous.certificate))
              'previous': previous.token,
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
          phoneName: name?.trim() ?? '',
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
            : _unreachable(server),
      );
    } finally {
      client.close();
    }
  }

  static String _unreachable(Uri server) =>
      'Can not reach ${server.authority}. Check that the viewer runs, that both '
      'devices are on the same network, that this app may use the local '
      'network, and that no firewall blocks the viewer.';

  Future<WebSocket> _openSocket(_Pairing pairing, HttpClient client) =>
      WebSocket.connect(
        pairing.server.replace(scheme: 'wss', path: '/live').toString(),
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer ${pairing.token}',
          'x-app-run': _appRun,
          'x-confirmed': '$_confirmedNumber',
          // Other letters are not allowed in a header.
          'x-name': Uri.encodeComponent(pairing.phoneName),
        },
        // That would compress on the main isolate; `encodeFrame` packs large
        // frames in the helper isolate instead.
        compression: CompressionOptions.compressionOff,
        customClient: client,
      );

  static bool _isRefused(Object error, int status) =>
      error is WebSocketException && error.httpStatusCode == status;

  /// With [isFirst], a person waits for the result: the phone then does not try
  /// again by itself, but throws.
  Future<void> _open({bool isFirst = false}) async {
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
      final socket = await _openSocket(
        pairing,
        client,
      ).timeout(const Duration(seconds: 15));
      if (attempt != _attempt) {
        unawaited(socket.close());
        return;
      }
      // The answer to a ping waits behind what is being sent, up to
      // [_maxUnacknowledgedBytes]: 20 s at 205 KB/s. The viewer uses the same.
      _socket = socket..pingInterval = const Duration(seconds: 20);
      if (isFirst) _save(pairing);
      _isWaiting = false;
      _failures = 0;
      _sentInQueue = 0;
      _unacknowledgedBytes = 0;
      _endRulesWhenLate();
      _rulesEnd = null;
      _rulesTimer?.cancel();
      socket.listen(
        (data) => _onMessage(socket, data),
        onError: (_) {},
        onDone: () => _onClosed(socket),
      );
      _setStatus(LiveViewerStatus.connected);
      _sendState();
    } catch (error) {
      if (attempt != _attempt) return;
      if (isOtherComputer) {
        // Its address may belong to another computer for now, so the phone
        // still remembers it.
        _stop(
          'Another computer answers at ${pairing.server.authority}, or the '
          'viewer there has a new key. Check the address, or type the new code. '
          'Nothing was sent.',
        );
      } else if (_isRefused(error, HttpStatus.unauthorized)) {
        _stop(
          'The computer no longer accepts this phone. Type the code it shows.',
        );
        _save(pairing.withoutToken());
        notifyListeners();
      } else if (isFirst) {
        _stop(
          _isRefused(error, HttpStatus.serviceUnavailable)
              ? 'Too many phones are connected to ${pairing.computerName}. '
                    'Disconnect one there first.'
              : _unreachable(pairing.server),
        );
      } else {
        return _retryLater();
      }
      if (isFirst) throw LiveViewerException(_error!);
    } finally {
      client.close();
    }
  }

  void _onClosed(WebSocket socket) {
    if (!identical(socket, _socket)) return;
    _socket = null;
    _isWatched = false;
    _droppedCount += _droppedSent.length;
    _droppedSent.clear();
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

  void _stop(String? reason) {
    _attempt++;
    _retryTimer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    _pairing = null;
    final socket = _socket;
    _socket = null;
    _isWatched = false;
    socket?.close();
    for (final queued in _queue) {
      queued.bytes ??= 0;
    }
    _queue.clear();
    _queuedBytes = 0;
    _sentInQueue = 0;
    _unacknowledgedBytes = 0;
    _droppedCount = 0;
    _droppedSent.clear();
    _lastNumber = 0;
    _confirmedNumber = 0;
    _appRun = _randomId();
    _viewerRun = null;
    _isWaiting = false;
    _failures = 0;
    _known.clear();
    _endControl('the phone disconnected', reason);
    _setStatus(LiveViewerStatus.off, error: reason);
  }

  void _rememberControl() {
    if (_saved case final saved?
        when saved.control != (remembersControl && _allowsControl)) {
      _save(saved);
    }
  }

  /// The person has to allow control again.
  void _endControl(String pausedReason, String? rulesReason) {
    _allowsControl = false;
    _rememberControl();
    _pauseSettings = const _PauseSettings();
    _releasePaused(pausedReason);
    _endRules(rulesReason);
  }

  Future<void> _restore(File file) async {
    try {
      final pairing = _Pairing.fromJson(
        jsonDecode(await file.readAsString()) as Map,
      );
      if (_saved != null || _status != LiveViewerStatus.off || _isDisposed) {
        return;
      }
      _saved = pairing;
      notifyListeners();
      if (!pairing.connects) return;
      _pairing = pairing;
      // Pausing and rules are not remembered, so they stay off.
      _allowsControl = remembersControl && pairing.control;
      _isWaiting = true;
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
    // This version knows `RuleMatch.unnamedGraphQL`.
    'unnamedGraphQL': true,
  });

  /// Queues a finished request for the computer.
  void capture(RequestDetails details) {
    if (_pairing == null) return;
    final number = ++_lastNumber;
    _known[number] = WeakReference(details);
    if (_known.length > 20000) _known.remove(_known.keys.first);
    final queued = _Queued(number, details);
    _queue.add(queued);
    if (_queue.length > maxQueueLength) _dropFirstQueued();
    notifyListeners();
    // Later, so that the app gets its response before the frame is built.
    // shortcut: Dio starts each further interceptor in a new event, so one added
    // after the inspector still waits for this; encode in an isolate if needed.
    Timer.run(() {
      _measure(queued);
      unawaited(_pump());
    });
  }

  /// Counts [queued] for [maxQueueBytes], unless it is gone already.
  void _measure(_Queued queued) {
    if (queued.bytes != null) return;
    final details = queued.details;
    queued.bytes = [
      details.headers,
      details.queryParameters,
      details.requestBody,
      details.graphqlRequestVars,
      details.responseBody,
    ].fold<int>(0, (sum, part) => sum + SlowRule.sizeOf(part));
    _queuedBytes += queued.bytes!;
    var isDropped = false;
    while (_queuedBytes > maxQueueBytes && _queue.length > 1) {
      _dropFirstQueued();
      isDropped = true;
    }
    if (isDropped && !_isDisposed) notifyListeners();
  }

  void _dropFirstQueued() {
    if (_sentInQueue > 0) {
      _droppedSent.add(_queue.first.number);
    } else {
      _droppedCount++;
    }
    _removeFirstQueued();
  }

  void _removeFirstQueued() {
    final removed = _queue.removeFirst();
    _queuedBytes -= removed.bytes ?? 0;
    // Not counted later.
    removed.bytes = 0;
    if (_sentInQueue > 0) {
      _sentInQueue--;
      _unacknowledgedBytes -= removed.sentBytes;
    }
  }

  Future<void> _pump() async {
    if (_isPumping) return;
    _isPumping = true;
    try {
      // Nothing is encoded while no page is open to show it.
      while (_socket != null &&
          _isWatched != false &&
          _sentInQueue < _queue.length &&
          _unacknowledgedBytes < _maxUnacknowledgedBytes) {
        final socket = _socket;
        final next = _queue.elementAt(_sentInQueue);
        Uint8List frame;
        try {
          frame = await encodeFrame(
            {
              't': 'request',
              'number': next.number,
              'againOf': ?_againOf[next.details],
            },
            next.details,
            onPhone: _asksForBodies,
            zlib: _takesZlib,
          );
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

  /// Sends all of a request that was sent without its large parts.
  Future<void> _onBody(int number) async {
    final socket = _socket;
    final details = _known[number]?.target;
    if (details == null) {
      return _send({'t': 'body', 'number': number, 'missing': true});
    }
    Uint8List frame;
    try {
      frame = await encodeFrame(
        {'t': 'body', 'number': number},
        details,
        zlib: _takesZlib,
      );
    } catch (_) {
      return _send({'t': 'body', 'number': number, 'missing': true});
    }
    if (identical(socket, _socket)) socket?.add(frame);
  }

  void _onReceived(int number) {
    while (_queue.isNotEmpty &&
        _sentInQueue > 0 &&
        _queue.first.number <= number) {
      _removeFirstQueued();
    }
    _confirmedNumber = number;
    _droppedSent.removeWhere((dropped) => dropped <= number);
    notifyListeners();
    unawaited(_pump());
  }

  void _onMessage(WebSocket socket, dynamic data) {
    // The last messages of a connection can come after it was replaced.
    if (!identical(socket, _socket) || data is! String) return;
    try {
      final message = jsonDecode(data) as Map<String, dynamic>;
      switch (message['t']) {
        case 'received':
          _onReceived(message['number'] as int);
        case 'hello':
          if (_viewerRun != null && _viewerRun != message['run']) {
            // It does not know the rules, so nobody could change them there.
            _endControl(
              'the viewer was restarted',
              'The viewer on the computer was restarted.',
            );
            _sendState();
          }
          _viewerRun = message['run'];
          _asksForBodies = message['bodies'] == true;
          _takesZlib = message['zlib'] == true;
          _onWatched(message);
        case 'watched':
          _onWatched(message);
        case 'body':
          unawaited(_onBody(message['number'] as int));
        case 'closing':
          _endControl(
            'the viewer was closed',
            'The viewer on the computer was closed.',
          );
          _isWaiting = true;
          notifyListeners();
        case 'bye':
          _stop('The connection was ended on the computer.');
          if (_saved case final saved?) {
            _save(saved.copyWith(connects: false));
          }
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

  bool get _canPause => _socket != null && _allowsControl && _isWatched == true;

  void _onWatched(Map<String, dynamic> message) {
    _isWatched = message.containsKey('watched')
        ? message['watched'] == true
        : null;
    if (_isWatched != true) _releasePaused('the viewer page was closed');
    notifyListeners();
    unawaited(_pump());
  }

  /// Waits for the computer. The result is what [apply] made of the edits, or
  /// `null` to continue unchanged: nobody answered in time, the connection was
  /// lost, or the person changed nothing.
  Future<T?> pause<T>({
    required bool isResponse,
    required RequestDetails shown,
    required T Function(Map<String, dynamic> edits) apply,
  }) async {
    final id = ++_lastPauseId;
    final paused = _Paused<T>(
      apply,
      () => _release(id, 'nobody answered in time'),
    );
    _paused[id] = paused..restart(answerTimeout);
    notifyListeners();
    unawaited(() async {
      try {
        final socket = _socket;
        final frame = await encodeFrame(
          {
            't': 'paused',
            'id': id,
            'isResponse': isResponse,
            'expiresIn': answerTimeout.inMilliseconds,
          },
          shown,
          zlib: _takesZlib,
        );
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

  /// For [LiveViewer.maxQueueBytes]; `null` until it is counted.
  int? bytes;
}

class _Pairing {
  _Pairing({
    required this.server,
    required this.certificate,
    required this.token,
    required this.computerName,
    required this.phoneName,
    this.connects = true,
    this.control = false,
  });

  factory _Pairing.fromJson(Map json) => _Pairing(
    server: Uri.parse(json['server'] as String),
    certificate: base64Decode(json['certificate'] as String),
    token: json['token'] as String?,
    computerName: json['computerName'] as String,
    phoneName: json['phoneName'] as String,
    connects: json['connects'] as bool,
    // Not in files of older versions.
    control: json['control'] == true,
  );

  final Uri server;
  final List<int> certificate;

  /// `null` when the computer no longer accepts it.
  final String? token;
  final String computerName;
  final String phoneName;

  /// Whether the app connects by itself when it starts. Not after the person
  /// disconnected.
  final bool connects;

  /// Whether the computer had control, in debug builds only.
  final bool control;

  _Pairing copyWith({
    Uri? server,
    String? phoneName,
    bool? connects,
    bool? control,
  }) => _Pairing(
    server: server ?? this.server,
    certificate: certificate,
    token: token,
    computerName: computerName,
    phoneName: phoneName ?? this.phoneName,
    connects: connects ?? this.connects,
    control: control ?? this.control,
  );

  _Pairing withoutToken() => _Pairing(
    server: server,
    certificate: certificate,
    token: null,
    computerName: computerName,
    phoneName: phoneName,
    connects: false,
  );

  Map<String, dynamic> toJson() => {
    'server': '$server',
    'certificate': base64Encode(certificate),
    'token': token,
    'computerName': computerName,
    'phoneName': phoneName,
    'connects': connects,
    'control': control,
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
  _Paused(this._apply, this._onTimeout);

  final T Function(Map<String, dynamic> edits) _apply;
  final completer = Completer<T?>();
  final void Function() _onTimeout;
  Timer? _timer;

  void restart(Duration timeout) {
    _timer?.cancel();
    _timer = Timer(timeout, _onTimeout);
  }

  /// Throws when the edits can not be used; the request then stays paused.
  void complete(Map<String, dynamic> edits) {
    final result = edits.isEmpty ? null : _apply(edits);
    _timer?.cancel();
    completer.complete(result);
  }
}
