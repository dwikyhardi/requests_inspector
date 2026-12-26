import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:args/args.dart';

import 'memory.dart';
import 'network.dart';
import 'qr_code.dart';
import 'viewer_server.dart';

const _defaultPhonePort = 9394;
const _defaultPagePort = 9395;

final _options = ArgParser()
  ..addOption(
    'port',
    help:
        'Port for phones on the local network.\n'
        '(defaults to $_defaultPhonePort, or a free one)',
  )
  ..addOption(
    'page-port',
    help:
        'Port for the page, on this computer only.\n'
        '(defaults to $_defaultPagePort, or a free one)',
  )
  ..addOption(
    'address',
    help: 'Address of this computer to show in the QR code.',
  )
  ..addFlag('open', defaultsTo: true, help: 'Open the page in the browser.')
  ..addFlag(
    'forget-phones',
    negatable: false,
    help:
        'Forget all phones and make a new key.\n'
        'Every phone needs a code again.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this text.');

/// Runs the viewer until it is stopped. Returns the exit code.
Future<int> run(List<String> arguments) async {
  final ArgResults options;
  final int? phonePort, pagePort;
  try {
    options = _options.parse(arguments);
    phonePort = _port(options, 'port');
    pagePort = _port(options, 'page-port');
    if (options.rest.isNotEmpty) {
      throw FormatException('Unknown argument "${options.rest.first}".');
    }
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\n\n${_options.usage}');
    return 64;
  }
  if (options.flag('help')) {
    stdout.writeln(
      'Shows the API requests of apps that use '
      'requests_inspector_plus, live on this computer.\n\n'
      'Usage: requests_inspector_viewer [options]\n\n${_options.usage}',
    );
    return 0;
  }

  final page = await _findPage();
  if (page == null) {
    stderr.writeln(
      'The page is missing from this copy of the viewer. In the '
      'repository, run `dart tool/build_page.dart` in '
      'packages/requests_inspector_viewer.',
    );
    return 70;
  }

  final memoryFile = Memory.defaultFile();
  final forgetsAll = options.flag('forget-phones');
  final memory = Memory.open(memoryFile, forgetsAll: forgetsAll);
  if (forgetsAll) {
    if (memory.error case final error? when memoryFile!.existsSync()) {
      stderr.writeln('The phones could not be forgotten: $error');
      return 70;
    }
    stdout.writeln(
      'All phones are forgotten, and there is a new key. A viewer that is '
      'already running still accepts them until you stop it.',
    );
  }
  final ViewerServer server;
  try {
    server = await _start(page, phonePort, pagePort, memory);
  } on SocketException catch (error) {
    stderr.writeln(
      'Can not listen on port ${error.port}: '
      '${error.osError?.message ?? error.message}. Choose another one with '
      '--port or --page-port.',
    );
    return 70;
  }
  final address = options.option('address');
  server.addresses = [
    ?address,
    for (final found in await localAddresses())
      if (found != address) found,
  ];

  _printWelcome(server);
  server.onEvent = (message) {
    if (message == 'New code') {
      _printCode(server);
    } else {
      stdout.writeln('• $message');
    }
  };

  final stopped = Completer<void>();
  void stop([_]) {
    if (!stopped.isCompleted) stopped.complete();
  }

  final signals = [
    ProcessSignal.sigint.watch().listen(stop),
    // Windows only knows Ctrl+C.
    if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(stop),
  ];
  final input = stdin.hasTerminal
      ? linesOf(stdin).listen(
          (line) =>
              line.trim().toLowerCase() == 'q' ? stop() : server.renewCode(),
        )
      : null;

  if (options.flag('open') && !await openBrowser(server.pageUrl)) {
    stdout.writeln('The browser did not open. Open the page yourself.');
  }

  await stopped.future;
  await Future.wait([for (final signal in signals) signal.cancel()]);
  // Waiting for this would wait for a key press.
  unawaited(input?.cancel());
  await server.close();
  return 0;
}

/// What is typed, also in a terminal that does not send UTF-8.
Stream<String> linesOf(Stream<List<int>> input) => input
    .transform(const Utf8Decoder(allowMalformed: true))
    .transform(const LineSplitter());

int? _port(ArgResults options, String name) {
  final text = options.option(name);
  if (text == null) return null;
  final port = int.tryParse(text);
  if (port == null || port < 1 || port > 65535) {
    throw FormatException('"$text" is not a port.');
  }
  return port;
}

/// Uses the default ports when they are free, so that the address stays the
/// same from one run to the next. Ports the person chose are never replaced.
Future<ViewerServer> _start(
  Directory page,
  int? phonePort,
  int? pagePort,
  Memory memory,
) async {
  Future<bool> isFree(InternetAddress address, int port) async {
    try {
      await (await ServerSocket.bind(address, port)).close();
      return true;
    } on SocketException {
      return false;
    }
  }

  return ViewerServer.start(
    page: page,
    memory: memory,
    phonePort:
        phonePort ??
        (await isFree(InternetAddress.anyIPv4, _defaultPhonePort)
            ? _defaultPhonePort
            : 0),
    pagePort:
        pagePort ??
        (await isFree(InternetAddress.loopbackIPv4, _defaultPagePort)
            ? _defaultPagePort
            : 0),
  );
}

Future<Directory?> _findPage() async {
  final index = await Isolate.resolvePackageUri(
    Uri.parse('package:requests_inspector_viewer/src/page/index.html'),
  );
  if (index == null) return null;
  final file = File.fromUri(index);
  return file.existsSync() ? file.parent : null;
}

void _printWelcome(ViewerServer server) {
  stdout.writeln(
    '\nPage, on this computer only (keep this link private):\n'
    '  ${server.pageUrl}\n',
  );
  _printCode(server);
  if (server.memory.error case final error?) {
    stdout.writeln(
      'Phones need a new code at every start, because they can not be '
      'remembered: $error\n',
    );
  } else if (server.memory.phones.isNotEmpty) {
    stdout.writeln(
      'Phones that connected before do not need a code. Start with '
      '--forget-phones to end that.\n',
    );
  }
  stdout.writeln(
    stdin.hasTerminal ? 'Enter: new code   q: stop\n' : 'Ctrl+C: stop\n',
  );
}

void _printCode(ViewerServer server) {
  final port = server.phonePort;
  final addresses = server.addresses;
  stdout
    ..writeln(
      'In the app, open the inspector, choose "Show on a computer" '
      'and type:\n',
    )
    ..writeln(
      '  Address  ${[for (final address in addresses) '$address:$port', if (addresses.isEmpty) 'no network found'].join('\n           ')}',
    )
    ..writeln('  Code     ${server.pairing.code}\n')
    ..writeln(
      'The code works for 10 minutes. Emulators and simulators: see '
      'the README for the address.\n',
    );
  if (stdout.hasTerminal && stdout.supportsAnsiEscapes) {
    final address = addresses.firstOrNull ?? '127.0.0.1';
    stdout.writeln(qrText(qrRows('${server.pairingLink(address)}')));
  }
}
