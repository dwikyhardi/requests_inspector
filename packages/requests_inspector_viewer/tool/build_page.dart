// Builds the page from apps/viewer into lib/src/page. Needs Flutter; run it
// before publishing, or to run the command from a copy of the repository:
//
//     dart tool/build_page.dart
import 'dart:async';
import 'dart:io';

Future<void> main() async {
  final package = File.fromUri(Platform.script).parent.parent;
  final app = Directory('${package.path}/../../apps/viewer').absolute;
  final page = Directory('${package.path}/lib/src/page');
  final build = Directory('${app.path}/build/web');

  await _flutter(app, ['pub', 'get']);
  await _flutter(app, [
    'build',
    'web',
    '--release',
    // No code made at run time, which the page's security policy forbids.
    '--csp',
    '--no-web-resources-cdn',
    '--no-wasm-dry-run',
  ]);

  // Other renderers, debug symbols and the service worker are never loaded.
  for (final file in build.listSync(recursive: true).whereType<File>()) {
    final path = _relative(file, build);
    if (path.startsWith('canvaskit/') &&
            !_canvasKit.any((name) => path == 'canvaskit/$name') ||
        path == 'flutter_service_worker.js' ||
        path.startsWith('flutter.js') ||
        path == 'version.json' ||
        path == '.last_build_id') {
      file.deleteSync();
    }
  }

  if (page.existsSync()) page.deleteSync(recursive: true);
  _copy(build, page);
  await _addFallbackFonts(File('${build.path}/main.dart.js'), page);

  final files = page.listSync(recursive: true).whereType<File>().toList();
  final size = files.fold(0, (sum, file) => sum + file.lengthSync());
  stdout.writeln('${files.length} files, ${size ~/ 1024} KB in ${page.path}');
}

const _canvasKit = [
  'canvaskit.js',
  'canvaskit.wasm',
  'chromium/canvaskit.js',
  'chromium/canvaskit.wasm',
];

/// Flutter draws text itself, so it needs a font for every script. It loads
/// them when they are needed, by default from Google. The page may not load
/// anything from the internet, so the same files are put next to it.
Future<void> _addFallbackFonts(File program, Directory page) async {
  final paths =
      RegExp(r'''["'](noto[a-z0-9]+/v\d+/[\w.-]+\.(?:woff2|ttf))["']''')
          .allMatches(program.readAsStringSync())
          .map((match) => match[1]!)
          .toSet()
          .toList();
  if (paths.length < 100) {
    throw StateError('Only ${paths.length} fonts found in ${program.path}');
  }
  // Kept between builds; the paths hold a version, so they never change.
  final cache = Directory('${program.parent.parent.path}/fallback_fonts');
  final client = HttpClient()..maxConnectionsPerHost = 12;
  try {
    final left = paths.iterator;
    Future<void> work() async {
      while (left.moveNext()) {
        final path = left.current;
        final file = File('${cache.path}/$path');
        if (!file.existsSync()) {
          final request = await client.getUrl(
            Uri.parse('https://fonts.gstatic.com/s/$path'),
          );
          final response = await request.close();
          if (response.statusCode != 200) {
            throw HttpException(
              'Status ${response.statusCode}',
              uri: request.uri,
            );
          }
          file.parent.createSync(recursive: true);
          final part = File('${file.path}.part');
          await response.pipe(part.openWrite());
          part.renameSync(file.path);
        }
        final target = File('${page.path}/fallback_fonts/$path');
        target.parent.createSync(recursive: true);
        file.copySync(target.path);
      }
    }

    await Future.wait([for (var i = 0; i < 12; i++) work()]);
  } finally {
    client.close(force: true);
  }
  File.fromUri(Platform.script.resolve('noto_fonts_license.txt'))
      .copySync('${page.path}/fallback_fonts/LICENSE.txt');
}

Future<void> _flutter(Directory app, List<String> arguments) async {
  final process = await Process.start(
    'flutter',
    arguments,
    workingDirectory: app.path,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  final code = await process.exitCode;
  if (code != 0) exit(code);
}

void _copy(Directory from, Directory to) {
  for (final file in from.listSync(recursive: true).whereType<File>()) {
    final target = File('${to.path}/${_relative(file, from)}');
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }
}

String _relative(File file, Directory root) =>
    file.path.substring(root.path.length + 1).replaceAll(r'\', '/');
