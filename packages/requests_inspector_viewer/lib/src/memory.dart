import 'dart:convert';
import 'dart:io';

import 'certificate.dart';

/// A phone that paired before. It connects again with its [token].
class KnownPhone {
  KnownPhone({
    required this.id,
    required this.name,
    required this.platform,
    required this.token,
  });

  KnownPhone.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      platform = json['platform'] as String,
      token = json['token'] as String;

  /// What the page gets instead of the token.
  final String id;
  String name;
  final String platform;
  final String token;

  /// Its source on the page while this viewer runs, so that its requests stay
  /// together when it disconnects and comes back.
  String? source;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'platform': platform,
    'token': token,
  };
}

/// What stays when the viewer stops, so that a phone needs a code only once:
/// the key of the viewer and the phones that paired. Never a request.
class Memory {
  Memory._(this._file, this.certificate, this.phones);

  /// Without a [file], everything is forgotten when the viewer stops. With
  /// [forgetsAll], a new key and no phones take the place of what it holds.
  factory Memory.open(File? file, {bool forgetsAll = false}) {
    if (!forgetsAll && file != null && file.existsSync()) {
      try {
        final json = jsonDecode(file.readAsStringSync());
        return Memory._(
          file,
          ViewerCertificate.fromPem(
            certificate: json['certificate'] as String,
            key: json['key'] as String,
          ),
          [for (final phone in json['phones'] as List) .fromJson(phone)],
        );
      } catch (failure) {
        // Never written over: the phones in it may still be there. Only the
        // system may say why, because the text of others can hold the key.
        return Memory._(null, ViewerCertificate.create(), [])
          ..error =
              '${failure is FileSystemException ? failure : '${file.path} is '
                        'damaged'}. Start with --forget-phones to replace it.';
      }
    }
    final memory = Memory._(file, ViewerCertificate.create(), []);
    return memory..save(replacesOther: forgetsAll);
  }

  /// In the folder for settings of the person who runs the viewer.
  static File? defaultFile() {
    final variables = Platform.environment;
    final home = variables['HOME'];
    final folder = switch (Platform.operatingSystem) {
      'windows' => variables['APPDATA'],
      'macos' when home != null => '$home/Library/Application Support',
      _ when variables['XDG_CONFIG_HOME']?.isNotEmpty ?? false =>
        variables['XDG_CONFIG_HOME'],
      _ when home != null => '$home/.config',
      _ => null,
    };
    if (folder == null) return null;
    return File('$folder/requests_inspector_viewer/phones.json');
  }

  static const _maxPhones = 100;

  final File? _file;
  final ViewerCertificate certificate;

  /// The one that connected last is at the end.
  final List<KnownPhone> phones;

  /// Why nothing is remembered, if that did not work.
  String? error;

  void add(KnownPhone phone) {
    phones
      ..remove(phone)
      ..add(phone);
    if (phones.length > _maxPhones) phones.removeAt(0);
    save();
  }

  void remove(KnownPhone phone) {
    phones.remove(phone);
    save();
  }

  // shortcut: two viewers at the same time overwrite each other's phones, and a
  // lost phone needs a code again. Merge the lists when people run several.
  void save({bool replacesOther = false}) {
    final file = _file;
    if (file == null) return;
    try {
      _makePrivate(file.parent);
      if (!replacesOther && file.existsSync() && !_isMine(file)) {
        // Or the key that somebody wanted to end would come back.
        error = 'another viewer made a new key.';
        return;
      }
      // Never half a file, also when the computer stops now.
      File('${file.path}.new')
        ..writeAsStringSync(
          jsonEncode({
            'certificate': certificate.certificatePem,
            'key': certificate.keyPem,
            'phones': phones,
          }),
          flush: true,
        )
        ..renameSync(file.path);
      error = null;
    } on IOException catch (failure) {
      error = '$failure';
    }
  }

  bool _isMine(File file) {
    try {
      final json = jsonDecode(file.readAsStringSync());
      return json is Map && json['key'] == certificate.keyPem;
    } on FormatException {
      return false;
    }
  }

  /// The file holds a key, so nobody else may open its folder. On Windows the
  /// folder for settings is private already.
  static void _makePrivate(Directory folder) {
    folder.createSync(recursive: true);
    bool isPrivate() =>
        Platform.isWindows || folder.statSync().mode & 0x3f == 0;
    if (!isPrivate()) Process.runSync('chmod', ['700', folder.path]);
    if (!isPrivate()) {
      throw FileSystemException('Others can open this folder', folder.path);
    }
  }
}
