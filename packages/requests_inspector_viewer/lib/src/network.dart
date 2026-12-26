import 'dart:io';

/// The addresses of this computer a phone can probably reach, best one first.
Future<List<String>> localAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  final found = [
    for (final interface in interfaces)
      for (final address in interface.addresses)
        if (!address.isLinkLocal) (interface.name, address.address),
  ];
  // Wi-Fi and cable before virtual networks of VPNs and containers.
  int rank((String, String) entry) {
    final (name, address) = entry;
    final isReal = RegExp(
      r'^(en|eth|wl|wi-?fi)',
      caseSensitive: false,
    ).hasMatch(name);
    final isHome = address.startsWith('192.168.');
    return (isReal ? 0 : 2) + (isHome ? 0 : 1);
  }

  found.sort((a, b) => rank(a).compareTo(rank(b)));
  return [for (final (_, address) in found) address];
}

/// Opens [url] in the default browser. Returns whether that could be started.
///
/// Detached, because on Linux `xdg-open` can be the browser itself: then it ends
/// only when the browser is closed, and Ctrl+C in the terminal would close it.
Future<bool> openBrowser(Uri url) async {
  final (command, arguments) = switch (Platform.operatingSystem) {
    'macos' => ('open', ['$url']),
    'windows' => ('rundll32', ['url.dll,FileProtocolHandler', '$url']),
    _ => ('xdg-open', ['$url']),
  };
  try {
    await Process.start(command, arguments, mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}
