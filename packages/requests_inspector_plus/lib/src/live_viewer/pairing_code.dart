import 'package:crypto/crypto.dart';

/// The code shown by the viewer: 20 characters, usually written in groups of 4.
///
/// The first 16 are the start of the SHA-256 of the viewer's certificate. The
/// phone uses them to check that it talks to the right computer before it sends
/// anything. The last 4 are a secret that proves to the computer that the
/// person has seen its screen.
class PairingCode {
  const PairingCode._(this._fingerprint, this.secret);

  factory PairingCode.parse(String text) {
    final code = text
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    if (code.length != _fingerprintLength + 4 ||
        code.split('').any((char) => !_alphabet.contains(char))) {
      throw const FormatException('The code has 20 letters and digits.');
    }
    return PairingCode._(
      code.substring(0, _fingerprintLength),
      code.substring(_fingerprintLength),
    );
  }

  static const _fingerprintLength = 16;

  /// Crockford base 32: no I, L, O or U, which are easy to misread.
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  final String _fingerprint;
  final String secret;

  bool matchesCertificate(List<int> der) => fingerprintOf(der) == _fingerprint;

  static String fingerprintOf(List<int> der) {
    final hash = sha256.convert(der).bytes;
    var bits = BigInt.zero;
    for (final byte in hash.take(_fingerprintLength * 5 ~/ 8)) {
      bits = (bits << 8) | BigInt.from(byte);
    }
    return [
      for (var i = _fingerprintLength - 1; i >= 0; i--)
        _alphabet[((bits >> (i * 5)) & BigInt.from(31)).toInt()],
    ].join();
  }
}
