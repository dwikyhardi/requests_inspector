// Builds the page from apps/viewer into lib/src/page. Run it before
// publishing, or to run the command from a copy of the repository:
//
//     dart tool/build_page.dart
//
// Needs Node, and Flutter to get the Dart packages that the page compiles to
// JavaScript. Users of the command need neither.
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final package = Platform.script.resolve('../');
  final app = Platform.script.resolve('../../../apps/viewer/');
  final page = Directory.fromUri(package.resolve('lib/src/page/'));
  final dist = Directory.fromUri(app.resolve('dist/'));

  final node = _json(app.resolve('package.json'))['engines']['node'] as String;
  final nodeVersion = await _version('node');
  final missing = [
    if (!_isNode(nodeVersion, node))
      'Node $node${nodeVersion == null ? '' : ' (this is $nodeVersion)'}',
    if (await _version('npm') == null) 'npm, which comes with Node',
    if (await _version('flutter') == null)
      'Flutter, to get the Dart packages of apps/viewer/core',
  ];
  if (missing.isNotEmpty) {
    stderr.writeln('To build the page, install:\n  ${missing.join('\n  ')}');
    exit(69);
  }

  await _run('flutter', ['pub', 'get'], app.resolve('core/'));
  await _run('npm', ['ci'], app);
  await _run('npm', ['run', 'core'], app);
  await _run('npm', ['run', 'build'], app);

  if (page.existsSync()) page.deleteSync(recursive: true);
  _copy(dist, page);
  File('${page.path}licenses.txt').writeAsStringSync(_licenses(package, app));
  // It is part of licenses.txt.
  File('${page.path}fonts/Roboto_LICENSE.txt').deleteSync();

  final files = page.listSync(recursive: true).whereType<File>().toList();
  final size = files.fold(0, (sum, file) => sum + file.lengthSync());
  stdout.writeln('${files.length} files, ${size ~/ 1024} KB in ${page.path}');
}

/// The licenses of everything in the page, for its Licenses button.
String _licenses(Uri package, Uri app) {
  String read(Uri file) => File.fromUri(file).readAsStringSync().trim();
  final sections = {
    'requests_inspector_viewer, the page itself': read(
      package.resolve('LICENSE'),
    ),
  };

  // The page bundles `dependencies` and what they need; the rest only builds.
  void bundled(String name) {
    final folder = app.resolve('node_modules/$name/');
    if (sections.containsKey(name)) return;
    sections[name] = read(folder.resolve('LICENSE'));
    (_json(folder.resolve('package.json'))['dependencies'] as Map? ?? {}).keys
        .cast<String>()
        .forEach(bundled);
  }

  (_json(app.resolve('package.json'))['dependencies'] as Map).keys
      .cast<String>()
      .forEach(bundled);
  sections['Roboto and Roboto Mono fonts, and Material icons, by Google'] =
      read(app.resolve('public/fonts/Roboto_LICENSE.txt'));

  // Every file that went into core.js, mapped to its package.
  final inputs = File.fromUri(app.resolve('src/generated/core.js.deps'))
      .readAsLinesSync()
      .where((line) => line.isNotEmpty);
  final sdk = Uri.parse(
    inputs.firstWhere((input) => input.endsWith('/lib/libraries.json')),
  ).resolve('../');
  final config = app.resolve('core/.dart_tool/package_config.json');
  final roots = {
    for (final entry in _json(config)['packages'] as List)
      entry['name'] as String: config.resolve(
        (entry['rootUri'] as String).replaceFirst(RegExp(r'/?$'), '/'),
      ),
  };
  // The longest first, in case a package is inside another one.
  final names = roots.keys.toList()
    ..sort((a, b) => '${roots[b]}'.length - '${roots[a]}'.length);
  final dart = <String>{};
  var usesSdk = false;
  for (final input in inputs) {
    if (input.startsWith('org-dartlang-sdk:') || input.startsWith('$sdk')) {
      usesSdk = true;
      continue;
    }
    final name = names.firstWhere(
      (name) => input.startsWith('${roots[name]}'),
      orElse: () => throw StateError('No package holds $input'),
    );
    // apps/viewer/core is the page itself.
    if (roots[name] != config.resolve('../')) dart.add(name);
  }
  if (usesSdk) sections['Dart SDK'] = read(sdk.resolve('LICENSE'));
  for (final name in dart.toList()..sort()) {
    final license = File.fromUri(roots[name]!.resolve('LICENSE'));
    if (!license.existsSync()) throw StateError('$name has no LICENSE file');
    sections['Dart package $name'] = read(license.uri);
  }

  final line = '=' * 80;
  return [
    'The licenses of the software and fonts in this page.',
    for (final MapEntry(:key, :value) in sections.entries)
      '$line\n$key\n$line\n\n$value\n',
  ].join('\n\n');
}

dynamic _json(Uri file) => jsonDecode(File.fromUri(file).readAsStringSync());

/// Whether `version` (such as v24.1.0) fits `engines` (such as >=24).
bool _isNode(String? version, String engines) {
  // shortcut: only `>=major` is understood, enough for package.json today.
  final major = int.tryParse(version?.substring(1).split('.').first ?? '');
  final needed = int.parse(engines.replaceFirst('>=', ''));
  return major != null && major >= needed;
}

/// The output of `tool --version`, or null without the tool.
Future<String?> _version(String tool) async {
  try {
    final result = await Process.run(tool, [
      '--version',
    ], runInShell: Platform.isWindows);
    return result.exitCode == 0 ? (result.stdout as String).trim() : null;
  } on ProcessException {
    return null;
  }
}

Future<void> _run(String tool, List<String> arguments, Uri folder) async {
  final process = await Process.start(
    tool,
    arguments,
    workingDirectory: Directory.fromUri(folder).path,
    mode: ProcessStartMode.inheritStdio,
    // npm and flutter are batch files on Windows.
    runInShell: Platform.isWindows,
  );
  final code = await process.exitCode;
  if (code != 0) exit(code);
}

void _copy(Directory from, Directory to) {
  for (final file in from.listSync(recursive: true).whereType<File>()) {
    final target = File('${to.path}${_relative(file, from)}');
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }
}

/// `root` ends with a separator.
String _relative(File file, Directory root) =>
    file.path.substring(root.path.length);
