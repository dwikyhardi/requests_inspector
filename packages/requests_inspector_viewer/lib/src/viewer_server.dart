import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'memory.dart';
import 'pairing.dart';
import 'qr_code.dart';
import 'store.dart';

/// The two listeners of the viewer and everything between them.
///
/// * Phones connect over the local network with TLS. Nothing is accepted from a
///   phone that did not pair.
/// * The page is served on 127.0.0.1 only. It needs the key in [pageUrl], and
///   the `Host` and `Origin` of every request are checked, so another website in
///   the same browser can not reach it.
class ViewerServer {
  ViewerServer._(
    this._phoneServer,
    this._pageServer,
    this.pairing,
    this.computerName,
    this._pageFiles,
    this._store,
    this.memory,
  );

  /// [phoneHost] is all interfaces, so that a phone can connect. Tests use the
  /// loopback address. Without [memory], every start needs new codes.
  static Future<ViewerServer> start({
    int phonePort = 0,
    int pagePort = 0,
    InternetAddress? phoneHost,
    Directory? page,
    String? computerName,
    Pairing Function(String fingerprint)? createPairing,
    Memory? memory,
  }) async {
    memory ??= Memory.open(null);
    final certificate = memory.certificate;
    final phoneServer = await HttpServer.bindSecure(
      phoneHost ?? InternetAddress.anyIPv4,
      phonePort,
      certificate.context,
    );
    final HttpServer pageServer;
    try {
      pageServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        pagePort,
      );
    } catch (_) {
      await phoneServer.close(force: true);
      rethrow;
    }
    final server = ViewerServer._(
      phoneServer,
      pageServer,
      (createPairing ?? Pairing.new)(certificate.fingerprint),
      cleanName(computerName ?? Platform.localHostname, 'computer'),
      page == null ? const {} : _listFiles(page),
      Store(),
      memory,
    );
    phoneServer
      ..idleTimeout = const Duration(seconds: 30)
      ..listen(server._onPhoneRequest, onError: (_) {});
    pageServer.listen(server._onPageRequest, onError: (_) {});
    return server;
  }

  static const protocolVersion = 1;
  static const _maxPhones = 50;
  static const _maxRules = 100;
  static const _maxSessionBytes = 1024 * 1024 * 1024;

  final HttpServer _phoneServer;
  final HttpServer _pageServer;
  final Pairing pairing;
  final String computerName;

  /// All files of the page by URL path. Nothing else can be requested.
  final Map<String, File> _pageFiles;
  final Store _store;

  /// The phones that may connect without a code.
  final Memory memory;
  final _key = _randomToken();

  /// Tells a phone that the viewer was started again.
  final _run = _randomToken();

  /// The phones of this run that did not disconnect, by the id of their source.
  final _phones = <String, _Phone>{};
  final _sessions = <String, String>{};
  final _pages = <WebSocket>{};
  final _commands = <String, _Command>{};
  final _newEntries = <Entry>[];
  final _removedIds = <int>[];
  Timer? _newEntriesTimer;
  int _lastSource = 0;

  /// How long the page waits for a body that stayed on the phone, once it was
  /// asked for.
  Duration bodyTimeout = const Duration(seconds: 20);
  final _fetching = <int, Future<bool>>{};

  /// Called when a phone connects or leaves, or a new code is made.
  void Function(String message)? onEvent;

  late final int phonePort = _phoneServer.port;
  late final int pagePort = _pageServer.port;

  Uri get pageUrl => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: pagePort,
    path: '/',
    queryParameters: {'key': _key},
  );

  /// What the QR code holds.
  Uri pairingLink(String address) => Uri(
    scheme: 'requests-inspector',
    host: address,
    port: phonePort,
    path: '/',
    queryParameters: {'code': pairing.code},
  );

  /// Set by the command: the addresses a phone can use, best one first.
  List<String> addresses = const [];

  void renewCode() {
    pairing.renew();
    _broadcast(_pairingMessage());
    onEvent?.call('New code');
  }

  Future<void> close() async {
    _newEntriesTimer?.cancel();
    for (final page in _pages) {
      unawaited(page.close());
    }
    // The phones still disconnect after this, and nobody needs to see it.
    _pages.clear();
    final online = [
      for (final phone in _phones.values)
        if (phone.socket != null) phone,
    ];
    for (final phone in online) {
      phone.send({'t': 'closing'});
      unawaited(phone.socket!.close());
    }
    // Until they answered, so that the message is not lost.
    await Future.wait([for (final phone in online) phone.gone.future])
        .timeout(const Duration(seconds: 1), onTimeout: () => const []);
    await Future.wait([
      _phoneServer.close(force: true),
      _pageServer.close(force: true),
    ]);
  }

  Future<void> _onPhoneRequest(HttpRequest request) async {
    try {
      // Only a browser sends this header, and no browser has business here.
      if (request.headers.value('origin') != null) {
        return await _reply(request, HttpStatus.forbidden);
      }
      switch ((request.method, request.uri.path)) {
        case ('POST', '/pair'):
          await _pair(request);
        case ('GET', '/live'):
          await _connectPhone(request);
        default:
          await _reply(request, HttpStatus.notFound);
      }
    } catch (_) {
      await _reply(request, HttpStatus.badRequest);
    }
  }

  Future<void> _pair(HttpRequest request) async {
    final body = <int>[];
    await for (final chunk in request.timeout(const Duration(seconds: 10))) {
      body.addAll(chunk);
      if (body.length > 4096) throw const FormatException('Too long');
    }
    final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;

    Future<void> refuse(int status, String message) =>
        _reply(request, status, {'message': message});

    if (json['version'] != protocolVersion) {
      return refuse(
        HttpStatus.upgradeRequired,
        'The viewer and the package in the app do not work together. Update '
        'both to the latest version.',
      );
    }
    if (_phones.length >= _maxPhones) {
      return refuse(HttpStatus.forbidden, 'Too many phones are connected.');
    }
    final result = pairing.check(json['secret']);
    if (result != PairingResult.accepted) {
      _broadcast(_pairingMessage());
      if (pairing.isLocked && result == PairingResult.wrong) {
        onEvent?.call('Too many wrong codes. Make a new code to pair again');
      }
      return refuse(HttpStatus.forbidden, switch (result) {
        PairingResult.wrong when !pairing.isLocked =>
          'The code is wrong. ${pairing.triesLeft} tries left.',
        PairingResult.expired =>
          'The code has expired. Make a new one on the computer.',
        _ => 'Too many wrong codes. Make a new one on the computer.',
      });
    }

    // The same phone with a new code, and not a second one.
    final previous = _knownWith(json['previous']);
    if (previous != null) _forget(previous);
    final known = KnownPhone(
      id: _randomToken(),
      name: cleanName(json['name'], 'phone'),
      platform: cleanName(json['platform'], ''),
      token: _randomToken(),
    )..source = previous?.source;
    memory.add(known);
    final phone = _arrive(known);
    onEvent?.call('${phone.name} paired');
    _broadcast(_sourcesMessage());
    _broadcast(_pairingMessage());
    await _reply(request, HttpStatus.ok, {
      'token': known.token,
      'computer': computerName,
    });
  }

  KnownPhone? _knownWith(Object? token) =>
      memory.phones.where((phone) => phone.token == token).firstOrNull;

  /// Shows [known] on the page, in the place it had before.
  _Phone _arrive(KnownPhone known) {
    final id = known.source ??= 'phone-${++_lastSource}';
    _sessions.remove(id);
    final phone = _phones[id] = _Phone(id: id, known: known);
    phone.name = _uniqueName(known.name, id);
    return phone;
  }

  /// [wanted], with a number when another source than [id] has it. A saved
  /// session tells its sources apart by name only.
  String _uniqueName(String wanted, String id) {
    final names = {
      for (final phone in _phones.values)
        if (phone.id != id) phone.name,
      for (final MapEntry(:key, :value) in _sessions.entries)
        if (key != id) value,
    };
    var name = wanted;
    for (var i = 2; names.contains(name); i++) {
      name = '$wanted $i';
    }
    return name;
  }

  Future<void> _connectPhone(HttpRequest request) async {
    final header = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
    final known = header.startsWith('Bearer ')
        ? _knownWith(header.substring(7))
        : null;
    if (known == null) return _reply(request, HttpStatus.unauthorized);
    var phone = _phones[known.source];
    if (phone == null) {
      if (_phones.length >= _maxPhones) {
        return _reply(request, HttpStatus.serviceUnavailable);
      }
      phone = _arrive(known);
      onEvent?.call('${phone.name} connected');
    }
    // It can have another name since the last time.
    final name = Uri.decodeComponent(request.headers.value('x-name') ?? '');
    known.name = cleanName(name, known.name);
    phone.name = _uniqueName(known.name, phone.id);
    memory.add(known);

    final appRun = request.headers.value('x-app-run');
    final confirmed = int.parse(request.headers.value('x-confirmed') ?? '0');
    final socket = await WebSocketTransformer.upgrade(
      request,
      compression: CompressionOptions.compressionOff,
    );
    // The phone answers a ping after what it is sending, up to 4 MB: 20 s at
    // 205 KB/s. The phone uses the same.
    socket.pingInterval = const Duration(seconds: 20);
    final previous = phone.socket;
    phone.socket = socket;
    unawaited(previous?.close());
    if (phone.appRun != appRun) {
      phone
        ..endBodies()
        ..appRun = appRun
        ..lastNumber = confirmed;
    }
    // Without a page nobody can answer, so the phone must not pause.
    // `bodies`: a large body may stay on the phone until somebody opens it.
    phone.send({
      't': 'hello',
      'run': _run,
      'watched': _pages.isNotEmpty,
      'bodies': true,
      // A large frame may come packed, marked by a first byte 0.
      'zlib': true,
    });
    // The phone continued them when the previous connection ended.
    _dropPaused(phone);
    // What was sent over that connection may be lost.
    _failCommands(phone);
    phone.askAgain();
    final connected = phone;
    final gone = phone.gone = Completer<void>();
    socket.listen(
      (message) => _onPhoneMessage(connected, socket, message),
      onError: (_) {},
      onDone: () {
        gone.complete();
        if (!identical(connected.socket, socket)) return;
        connected.socket = null;
        _dropPaused(connected);
        _failCommands(connected);
        connected.endBodies();
        _broadcast(_sourcesMessage());
        _broadcast(_pairingMessage());
      },
    );
    _broadcast(_sourcesMessage());
    _broadcast(_pairingMessage());
  }

  void _onPhoneMessage(_Phone phone, WebSocket socket, dynamic data) {
    if (!identical(phone.socket, socket)) return;
    try {
      if (data is Uint8List) {
        final (header, parts) = splitFrame(unpackFrame(data));
        final summary = cleanSummary(header['summary'] as Map<String, dynamic>);
        switch (header['t']) {
          case 'request':
            _onRequest(phone, header, summary, parts);
          case 'paused':
            _onPaused(phone, header, summary, parts);
          case 'body':
            phone.bodies.remove(header['number'])?.complete(parts);
        }
        return;
      }
      final message = jsonDecode(data as String) as Map<String, dynamic>;
      switch (message['t']) {
        case 'state':
          phone
            ..control = message['control'] == true
            ..pause = message['pause'] as Map<String, dynamic>
            ..activeRules = message['rules'] as List? ?? const []
            ..unnamedGraphQL = message['unnamedGraphQL'] == true;
          _broadcast(_sourcesMessage());
        case 'resumed':
          if (phone.paused.remove(message['id']) != null) {
            _broadcast(_pausedMessage());
          }
        case 'body':
          phone.bodies.remove(message['number'])?.complete(null);
        case 'result':
          final command = _commands.remove(message['command']);
          command?.answer(message['error'] as String?, message['data']);
        case 'bye':
          _removePhone(phone, tellPhone: false);
        case 'forget':
          _removePhone(phone, tellPhone: false);
          _forget(phone.known);
      }
    } catch (_) {
      // Not a message of this protocol. A phone can not break the viewer.
    }
  }

  void _onRequest(
    _Phone phone,
    Map<String, dynamic> header,
    Map<String, dynamic> summary,
    Uint8List parts,
  ) {
    final number = header['number'] as int;
    // After a reconnect the phone repeats what was not confirmed.
    if (number > phone.lastNumber) {
      final missing = number - phone.lastNumber - 1;
      phone.lastNumber = number;
      if (missing > 0) {
        phone.dropped += missing;
        _broadcast(_sourcesMessage());
      }
      final againOf = header['againOf'];
      _add(
        Entry(
          id: _store.nextId(),
          source: phone.id,
          number: number,
          appRun: phone.appRun,
          summary: {
            ...summary,
            'againOf': againOf is int
                ? _store.entries
                      .where(
                        (entry) =>
                            entry.source == phone.id &&
                            entry.appRun == phone.appRun &&
                            entry.number == againOf,
                      )
                      .firstOrNull
                      ?.id
                : null,
          },
          parts: parts,
        ),
      );
    }
    phone.send({'t': 'received', 'number': number});
  }

  void _add(Entry entry) {
    _removedIds.addAll(_store.add(entry));
    _newEntries.add(entry);
    // The page draws at most ten times per second, however busy the app is,
    // also when each new request pushes out the oldest one.
    _newEntriesTimer ??= Timer(const Duration(milliseconds: 100), () {
      _newEntriesTimer = null;
      if (_removedIds.isNotEmpty) {
        _broadcast({'t': 'removed', 'ids': _removedIds});
        _removedIds.clear();
      }
      _newEntries.removeWhere((entry) => _store[entry.id] == null);
      _broadcast({'t': 'entries', 'items': _newEntries});
      _newEntries.clear();
    });
  }

  void _onPaused(
    _Phone phone,
    Map<String, dynamic> header,
    Map<String, dynamic> summary,
    Uint8List parts,
  ) {
    final id = header['id'] as int;
    phone.paused[id] = _PausedRequest(
      key: '${phone.id}-$id',
      id: id,
      isResponse: header['isResponse'] == true,
      summary: summary,
      parts: parts,
      expiresAt: DateTime.now().add(
        Duration(milliseconds: header['expiresIn'] as int),
      ),
    );
    _broadcast(_pausedMessage());
  }

  void _dropPaused(_Phone phone) {
    if (phone.paused.isEmpty) return;
    phone.paused.clear();
    _broadcast(_pausedMessage());
  }

  void _failCommands(_Phone phone) {
    _commands.removeWhere((_, command) {
      if (command.phone != phone.id) return false;
      command.answer(
        'The phone disconnected before it answered, so it may have done this. '
        'Check before you try again.',
      );
      return true;
    });
  }

  void _removePhone(_Phone phone, {required bool tellPhone}) {
    if (tellPhone) phone.send({'t': 'bye'});
    final socket = phone.socket;
    phone.socket = null;
    unawaited(socket?.close());
    _dropPaused(phone);
    _failCommands(phone);
    phone.endBodies();
    _phones.remove(phone.id);
    // What it sent stays in the list until somebody clears it.
    _sessions[phone.id] = phone.name;
    _dropEmptySessions();
    _broadcast(_sourcesMessage());
    _broadcast(_pairingMessage());
    onEvent?.call('${phone.name} disconnected');
  }

  /// The phone needs a code to connect again.
  void _forget(KnownPhone known) {
    if (_phones[known.source] case final phone?) {
      _removePhone(phone, tellPhone: true);
    }
    memory.remove(known);
    _broadcast(_pairingMessage());
  }

  void _dropEmptySessions() {
    final used = {for (final entry in _store.entries) entry.source};
    _sessions.removeWhere((id, _) => !used.contains(id));
  }

  Future<void> _onPageRequest(HttpRequest request) async {
    try {
      final hosts = {'127.0.0.1:$pagePort', 'localhost:$pagePort'};
      final origin = request.headers.value('origin');
      // A website that points its own name at 127.0.0.1 has another Host.
      if (!hosts.contains(request.headers.value('host')) ||
          origin != null && !hosts.any((host) => origin == 'http://$host')) {
        return await _reply(request, HttpStatus.forbidden);
      }
      final path = request.uri.path;
      if (!path.startsWith('/api/')) return await _servePage(request, path);
      if (request.uri.queryParameters['key'] != _key) {
        return await _reply(request, HttpStatus.unauthorized);
      }
      switch ((request.method, path)) {
        case ('GET', '/api/live') when origin != null:
          await _connectPage(request);
        case ('GET', '/api/session'):
          await _saveSession(request);
        case ('POST', '/api/session'):
          await _openSession(request);
        case ('GET', _) when path.startsWith('/api/requests/'):
          final entry = _store[int.tryParse(p.url.basename(path))];
          final isLate = entry != null && await _fetchBody(entry);
          await _sendParts(
            request,
            entry?.parts,
            // What the phone sent, without the parts it kept.
            status: entry?.summary['onPhone'] == null
                ? HttpStatus.ok
                : isLate
                ? HttpStatus.gatewayTimeout
                : HttpStatus.gone,
          );
        case ('GET', _) when path.startsWith('/api/paused/'):
          await _sendParts(
            request,
            _findPaused(p.url.basename(path))?.$2.parts,
          );
        default:
          await _reply(request, HttpStatus.notFound);
      }
    } catch (_) {
      await _reply(request, HttpStatus.badRequest);
    }
  }

  void _secure(HttpResponse response) {
    response.headers
      ..set(
        'content-security-policy',
        "default-src 'none'; script-src 'self'; style-src 'self'; "
            "img-src 'self' data:; font-src 'self'; connect-src 'self' "
            'ws://127.0.0.1:$pagePort ws://localhost:$pagePort; '
            "worker-src 'self'; base-uri 'none'; form-action 'none'; "
            "frame-ancestors 'none'; "
            // Captured text can never become HTML or a script on the page.
            "require-trusted-types-for 'script'; trusted-types viewer",
      )
      ..set('x-content-type-options', 'nosniff')
      ..set('x-frame-options', 'DENY')
      ..set('referrer-policy', 'no-referrer')
      ..set('cross-origin-resource-policy', 'same-origin')
      ..set('cache-control', 'no-store');
  }

  Future<void> _servePage(HttpRequest request, String path) async {
    final file = _pageFiles[path == '/' ? '/index.html' : path];
    if (request.method != 'GET' || file == null) {
      return _reply(request, HttpStatus.notFound);
    }
    _secure(request.response);
    request.response.headers.set('content-type', _contentType(file.path));
    await request.response.addStream(file.openRead());
    await request.response.close();
  }

  Future<void> _sendParts(
    HttpRequest request,
    Uint8List? parts, {
    int status = HttpStatus.ok,
  }) async {
    if (parts == null) return _reply(request, HttpStatus.notFound);
    _secure(request.response);
    request.response.statusCode = status;
    request.response.headers.set('content-type', 'text/plain; charset=utf-8');
    request.response.add(parts);
    await request.response.close();
  }

  /// Asks the phone for the parts of [entry] it kept, once for each entry.
  /// Says whether the phone did not answer in time.
  Future<bool> _fetchBody(Entry entry) async {
    if (entry.summary['onPhone'] == null) return false;
    return _fetching[entry.id] ??= _askPhone(entry).whenComplete(() {
      // Not `=>`: whenComplete would wait for the future it removes.
      _fetching.remove(entry.id);
    });
  }

  Future<bool> _askPhone(Entry entry) async {
    final phone = _phones[entry.source];
    if (phone == null) return false;
    // One at a time, so that the bodies wait on the phone, not in the
    // connection in front of the answer to a ping.
    final turn = phone.asking;
    final done = Completer<void>();
    phone.asking = done.future;
    try {
      await turn;
      final number = entry.number;
      // After a restart the same number is another request.
      if (!identical(_phones[entry.source], phone) ||
          phone.socket == null ||
          number == null ||
          phone.appRun != entry.appRun) {
        return false;
      }
      var answer = phone.bodies[number];
      if (answer == null) {
        answer = phone.bodies[number] = Completer();
        phone.askForBody(number);
        // Also when it comes too late for the page that waits.
        unawaited(
          answer.future.then((parts) {
            if (parts == null || _store[entry.id] == null) return;
            _store.replaceParts(entry, parts);
            entry.summary.remove('onPhone');
          }),
        );
      }
      phone.wanted = number;
      var isLate = false;
      await answer.future.timeout(
        bodyTimeout,
        onTimeout: () {
          isLate = true;
          return null;
        },
      );
      return isLate;
    } finally {
      phone.wanted = null;
      done.complete();
    }
  }

  Future<void> _saveSession(HttpRequest request) async {
    _secure(request.response);
    final time = DateTime.now()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(RegExp('[T:]'), '-');
    request.response.headers
      ..set('content-type', 'application/octet-stream')
      ..set(
        'content-disposition',
        'attachment; filename="requests-$time.session"',
      );
    await request.response.addStream(
      Stream.fromIterable(SessionFile.write(_store.entries.toList(), _nameOf)),
    );
    await request.response.close();
  }

  /// Of a source that was opened from a file before it was saved again.
  static final _openedSuffix = RegExp(r' \(opened\)( \d+)?$');

  Future<void> _openSession(HttpRequest request) async {
    if (request.contentLength > _maxSessionBytes) {
      return _reply(request, HttpStatus.requestEntityTooLarge, {
        'message': 'This file is too large.',
      });
    }
    final ids = <String, String>{};
    final entryIds = <Object?, int>{};
    try {
      final lines = utf8.decoder.bind(request).transform(const LineSplitter());
      await for (final saved in SessionFile.read(lines)) {
        final id = ids[saved.source] ??= 'session-${++_lastSource}';
        if (!_sessions.containsKey(id)) {
          final name = saved.source.replaceFirst(_openedSuffix, '');
          _sessions[id] = _uniqueName(
            '${cleanName(name, 'phone')} (opened)',
            id,
          );
          _broadcast(_sourcesMessage());
        }
        final entryId = _store.nextId();
        if (saved.id != null) entryIds[saved.id] = entryId;
        _add(
          Entry(
            id: entryId,
            source: id,
            summary: {...saved.summary, 'againOf': entryIds[saved.againOf]},
            parts: saved.parts,
          ),
        );
      }
      _dropEmptySessions();
      await _reply(request, HttpStatus.ok, {});
    } catch (_) {
      _store.removeWhere((entry) => ids.values.contains(entry.source));
      _dropEmptySessions();
      _broadcastAll();
      await _reply(request, HttpStatus.badRequest, {
        'message': 'This is not a session saved by the viewer.',
      });
    }
  }

  Future<void> _connectPage(HttpRequest request) async {
    final page = await WebSocketTransformer.upgrade(
      request,
      compression: CompressionOptions.compressionOff,
    );
    _pages.add(page);
    if (_pages.length == 1) _tellWatched();
    page.listen(
      (message) => _onPageMessage(page, message),
      onError: (_) {},
      onDone: () {
        if (_pages.remove(page) && _pages.isEmpty) _tellWatched();
      },
    );
    _sendAll(page);
  }

  /// Tells the phones whether a page is open that can answer a paused request.
  void _tellWatched() {
    for (final phone in _phones.values) {
      phone.send({'t': 'watched', 'watched': _pages.isNotEmpty});
    }
  }

  void _sendAll(WebSocket page) {
    // Entries that still wait for the timer are part of this message too. The
    // page ignores the ones it already has.
    for (final message in [
      _sourcesMessage(),
      _pairingMessage(),
      _pausedMessage(),
      {'t': 'all', 'items': _store.entries.toList()},
      for (final phone in _phones.values) _rulesMessage(phone),
    ]) {
      page.add(jsonEncode(message));
    }
  }

  void _broadcastAll() => _pages.forEach(_sendAll);

  void _broadcast(Map<String, dynamic> message) {
    if (_pages.isEmpty) return;
    final text = jsonEncode(message);
    for (final page in _pages) {
      page.add(text);
    }
  }

  Map<String, dynamic> _sourcesMessage() => {
    't': 'sources',
    'items': [
      for (final phone in _phones.values) phone.toJson(),
      for (final MapEntry(:key, :value) in _sessions.entries)
        {'id': key, 'name': value},
    ],
  };

  Map<String, dynamic> _pairingMessage() {
    final address = addresses.firstOrNull ?? '127.0.0.1';
    return {
      't': 'pairing',
      'isOpen': pairing.isOpen,
      'isLocked': pairing.isLocked,
      'expiresAt': pairing.expiresAt.millisecondsSinceEpoch,
      'code': pairing.code,
      'addresses': [for (final address in addresses) '$address:$phonePort'],
      'qr': qrRows('${pairingLink(address)}'),
      'known': [
        for (final known in memory.phones.reversed)
          {
            'id': known.id,
            'name': _phones[known.source]?.name ?? known.name,
            'isConnected': _phones[known.source]?.socket != null,
          },
      ],
    };
  }

  Map<String, dynamic> _pausedMessage() => {
    't': 'paused',
    'items': [
      for (final phone in _phones.values)
        for (final paused in phone.paused.values)
          {'source': phone.id, ...paused.toJson()},
    ],
  };

  /// All rules the page made for [phone], also those that are off. Apart from
  /// the sources, because a rule can hold a large body.
  Map<String, dynamic> _rulesMessage(_Phone phone) => {
    't': 'rules',
    'source': phone.id,
    'items': phone.rules,
  };

  (_Phone, _PausedRequest)? _findPaused(Object? key) {
    for (final phone in _phones.values) {
      for (final paused in phone.paused.values) {
        if (paused.key == key) return (phone, paused);
      }
    }
    return null;
  }

  String _nameOf(String source) =>
      _phones[source]?.name ?? _sessions[source] ?? 'phone';

  void _onPageMessage(WebSocket page, dynamic data) {
    Map<String, dynamic> message;
    try {
      message = jsonDecode(data as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final id = message['command'];
    final command = _Command((error, [data]) {
      // The page may be closed before the phone answers.
      if (id == null || !_pages.contains(page)) return;
      page.add(
        jsonEncode({
          't': 'result',
          'command': id,
          'error': error,
          'data': data,
        }),
      );
    });
    try {
      switch (message['t']) {
        case 'newCode':
          renewCode();
        case 'clear':
          _store.removeWhere((_) => true);
          _newEntries.clear();
          _removedIds.clear();
          for (final phone in _phones.values) {
            phone.dropped = 0;
          }
          _dropEmptySessions();
          _broadcastAll();
        case 'removePhone':
          final phone = _phones[message['source']];
          if (phone != null) _removePhone(phone, tellPhone: true);
        case 'forgetPhone':
          memory.phones
              .where((known) => known.id == message['phone'])
              .toList()
              .forEach(_forget);
        case 'pause':
          _controlled(message['source'])
              .send({'t': 'pause', 'settings': message['settings']});
          command.answer(null);
        case 'hold':
          final (phone, paused) = _pausedFor(message);
          paused.expiresAt = DateTime.now().add(const Duration(minutes: 5));
          phone.send({'t': 'hold', 'id': paused.id});
          _broadcast(_pausedMessage());
        case 'resume':
          final (phone, paused) = _pausedFor(message);
          _forward(command, phone, {
            't': 'resume',
            'id': paused.id,
            'edits': _decodeEdits(message['edits']),
          });
        case 'send':
          final (phone, number) = _phoneWith(message['id']);
          _forward(command, phone, {
            't': 'send',
            'number': number,
            'edits': _decodeEdits(message['edits']),
          });
        case 'preview':
          final (phone, number) = _phoneWith(message['id']);
          _forward(command, phone, {
            't': 'preview',
            'number': number,
            'rule': message['rule'],
          });
        case 'rules':
          final phone = _controlled(message['source']);
          final (rules, active) = _readRules(message['items']);
          // Only what the phone accepted is kept, and the phone tells which
          // rules are on.
          final saving = _Command((error, [data]) {
            if (error == null) {
              phone.rules = rules;
              _broadcast(_rulesMessage(phone));
            }
            command.answer(error, data);
          });
          _forward(saving, phone, {'t': 'rules', 'items': active});
      }
    } on _Refused catch (refused) {
      command.answer(refused.message);
    } catch (_) {
      command.answer('The viewer could not do this.');
    }
  }

  /// The phone that has the request [id]. It follows from the request, so it can
  /// not be the wrong one.
  (_Phone, int) _phoneWith(Object? id) {
    final entry = _store[id];
    final number = entry?.number;
    if (number == null || entry!.summary['viewOnly'] != null) {
      throw const _Refused('No phone can send this request again.');
    }
    final phone = _controlled(entry.source);
    if (phone.appRun != entry.appRun) {
      throw const _Refused(
        'The app was restarted or disconnected since this request, so it can '
        'not send it again.',
      );
    }
    return (phone, number);
  }

  /// All rules without the switch, and those that are switched on.
  static (List<Map<String, dynamic>>, List<Map<String, dynamic>>) _readRules(
    Object? items,
  ) {
    final rules = <Map<String, dynamic>>[];
    final active = <Map<String, dynamic>>[];
    final ids = <String>{};
    for (final item in items as List) {
      final rule = {...item as Map<String, dynamic>};
      final isOn = rule.remove('isOn') == true;
      if (!ids.add(rule['id'] as String)) {
        throw const _Refused('Two rules have the same id.');
      }
      rules.add(rule);
      if (isOn) active.add(rule);
    }
    if (rules.length > _maxRules) {
      throw const _Refused('One phone can have at most $_maxRules rules.');
    }
    return (rules, active);
  }

  _Phone _controlled(Object? source) {
    final phone = _phones[source];
    if (phone == null) {
      throw const _Refused('This phone is no longer connected.');
    }
    if (phone.socket == null) {
      // Never keep an action for later: by then nobody expects it.
      throw _Refused('${phone.name} is offline. Nothing was sent.');
    }
    if (!phone.control) {
      throw _Refused('Turn on "Control from computer" on ${phone.name} first.');
    }
    return phone;
  }

  (_Phone, _PausedRequest) _pausedFor(Map<String, dynamic> message) =>
      _findPaused(message['key']) ??
      (throw const _Refused('This request already continued.'));

  void _forward(_Command command, _Phone phone, Map<String, dynamic> message) {
    final id = _randomToken();
    command.phone = phone.id;
    _commands[id] = command;
    phone.send({...message, 'command': id});
  }

  static const _editable = {
    'requestMethod',
    'url',
    'headers',
    'queryParameters',
    'requestBody',
    'graphqlRequestVars',
    'statusCode',
    'responseHeaders',
    'responseBody',
  };

  /// The page sends each edited part as JSON text. It is decoded here because
  /// JavaScript would round large numbers.
  // shortcut: a whole number over 64 bits is refused, because Dart rounds it
  // here and on the phone; send the text itself when somebody needs one.
  static Map<String, dynamic> _decodeEdits(Object? edits) {
    if (edits == null) return const {};
    return (edits as Map<String, dynamic>).map((part, text) {
      if (!_editable.contains(part)) throw _Refused('Can not edit $part.');
      final value = jsonDecode(text as String);
      for (final match in _textOrNumber.allMatches(text)) {
        final number = match[0]!;
        if (_wholeNumber.hasMatch(number) && int.tryParse(number) == null) {
          throw _Refused(
            'The number $number is too large to be sent exactly. Nothing was '
            'sent. Write it in quotes, or as a smaller one.',
          );
        }
      }
      return MapEntry(part, value);
    });
  }

  static final _textOrNumber = RegExp(
    r'"[^"\\]*(?:\\.[^"\\]*)*"|-?\d[\d.eE+-]*',
  );
  static final _wholeNumber = RegExp(r'^-?\d+$');

  Future<void> _reply(
    HttpRequest request,
    int status, [
    Map<String, dynamic>? json,
  ]) async {
    try {
      final response = request.response..statusCode = status;
      _secure(response);
      if (json != null) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(json));
      }
      await response.close();
    } catch (_) {
      // Already answered, or the other side is gone.
    }
  }

  static Map<String, File> _listFiles(Directory page) => {
    for (final file in page.listSync(recursive: true).whereType<File>())
      '/${p.split(p.relative(file.path, from: page.path)).join('/')}': file,
  };

  static String _contentType(String path) => switch (p.extension(path)) {
    '.html' => 'text/html; charset=utf-8',
    '.js' => 'text/javascript; charset=utf-8',
    '.css' => 'text/css; charset=utf-8',
    '.ttf' => 'font/ttf',
    '.txt' => 'text/plain; charset=utf-8',
    _ => 'application/octet-stream',
  };

  static String _randomToken() {
    final random = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 32; i++) random.nextInt(256)])
        .replaceAll('=', '');
  }

  /// A name from another device, safe to print in a terminal.
  static String cleanName(Object? name, String fallback) {
    if (name is! String) return fallback;
    final clean = name
        .replaceAll(
          RegExp(
            r'[\x00-\x1f\x7f-\x9f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069]',
          ),
          '',
        )
        .trim();
    if (clean.isEmpty) return fallback;
    return String.fromCharCodes(clean.runes.take(40));
  }
}

class _Phone {
  _Phone({required this.id, required this.known}) : name = known.name;

  final String id;
  final KnownPhone known;

  /// With a number when several phones have the same name.
  String name;
  final paused = <int, _PausedRequest>{};
  WebSocket? socket;

  /// Done when the other side of [socket] closed it too.
  Completer<void> gone = Completer();
  String? appRun;
  int lastNumber = 0;
  int dropped = 0;
  bool control = false;
  Map<String, dynamic> pause = const {};
  List<Map<String, dynamic>> rules = const [];

  /// The ids of the rules the phone carries out, as it said last.
  List activeRules = const [];

  /// Whether it knows rules for GraphQL requests without an operation name. An
  /// older version ignores that condition.
  bool unnamedGraphQL = false;

  /// Bodies asked for that did not come yet, by the number of their request.
  /// `null`: not on the phone.
  final bodies = <int, Completer<Uint8List?>>{};

  /// The body that a page waits for now.
  int? wanted;

  /// Done when the body asked for last has come, or not.
  Future<void> asking = Future.value();

  void askForBody(int number) => send({'t': 'body', 'number': number});

  /// The others are asked for when somebody opens them again.
  void askAgain() {
    final number = wanted;
    final answer = bodies.remove(number);
    endBodies();
    if (number == null || answer == null) return;
    bodies[number] = answer;
    askForBody(number);
  }

  void endBodies() {
    for (final answer in bodies.values) {
      answer.complete(null);
    }
    bodies.clear();
  }

  void send(Map<String, dynamic> message) => socket?.add(jsonEncode(message));

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'isPhone': true,
    'isOnline': socket != null,
    'control': control,
    'pause': pause,
    'activeRules': activeRules,
    'unnamedGraphQL': unnamedGraphQL,
    'dropped': dropped,
  };
}

class _PausedRequest {
  _PausedRequest({
    required this.key,
    required this.id,
    required this.isResponse,
    required this.summary,
    required this.parts,
    required this.expiresAt,
  });

  final String key;
  final int id;
  final bool isResponse;
  final Map<String, dynamic> summary;
  final Uint8List parts;
  DateTime expiresAt;

  Map<String, dynamic> toJson() => {
    'key': key,
    'isResponse': isResponse,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
    ...summary,
  };
}

class _Command {
  _Command(this.answer);

  final void Function(String? error, [Object? data]) answer;
  String? phone;
}

class _Refused implements Exception {
  const _Refused(this.message);

  final String message;
}
