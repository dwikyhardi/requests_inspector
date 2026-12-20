import 'dart:math';

import 'certificate.dart';

enum PairingResult { accepted, wrong, expired, locked }

/// The code a person types on the phone.
///
/// The secret part is short, so there are few tries and little time. After that
/// a person at the computer has to ask for a new code.
class Pairing {
  Pairing(this._fingerprint, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    renew();
  }

  static const lifetime = Duration(minutes: 10);
  static const maxWrongTries = 5;

  final String _fingerprint;
  final DateTime Function() _now;
  final _random = Random.secure();

  late String _secret;
  late DateTime _expiresAt;
  int _wrongTries = 0;

  DateTime get expiresAt => _expiresAt;

  bool get isLocked => _wrongTries >= maxWrongTries;

  bool get isOpen => !isLocked && _now().isBefore(_expiresAt);

  int get triesLeft => maxWrongTries - _wrongTries;

  /// The code in groups of four.
  String get code {
    final code = '$_fingerprint$_secret';
    return [for (var i = 0; i < code.length; i += 4) code.substring(i, i + 4)]
        .join('-');
  }

  void renew() {
    _secret = [
      for (var i = 0; i < 4; i++)
        ViewerCertificate.alphabet[_random.nextInt(32)],
    ].join();
    _expiresAt = _now().add(lifetime);
    _wrongTries = 0;
  }

  PairingResult check(Object? secret) {
    if (isLocked) return PairingResult.locked;
    if (!_now().isBefore(_expiresAt)) return PairingResult.expired;
    if (secret == _secret) return PairingResult.accepted;
    _wrongTries++;
    return PairingResult.wrong;
  }
}
