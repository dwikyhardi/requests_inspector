import 'dart:io';

import 'package:requests_inspector_viewer/src/command.dart';

Future<void> main(List<String> arguments) async {
  final code = await run(arguments);
  await stdout.flush();
  exit(code);
}
