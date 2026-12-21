// Serves a built page with the real server of the viewer, with the same
// headers and security, but without phones or saved data. For the browser
// tests in apps/viewer:
//
//     dart tool/serve_page.dart <folder with index.html>
//
// Prints the address of the page, and stops when its input closes.
import 'dart:io';

import 'package:requests_inspector_viewer/src/viewer_server.dart';

Future<void> main(List<String> arguments) async {
  final server = await ViewerServer.start(
    phoneHost: InternetAddress.loopbackIPv4,
    page: Directory(arguments.single),
    computerName: 'Computer',
  );
  stdout.writeln(server.pageUrl);
  await stdin.drain<void>();
  await server.close();
  exit(0);
}
