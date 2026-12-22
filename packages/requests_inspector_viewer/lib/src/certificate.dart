import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';

/// The key of this viewer and its self-signed certificate.
///
/// No authority has to trust it: the phone compares it with the pairing code.
class ViewerCertificate {
  ViewerCertificate.fromPem({required String certificate, required String key})
    : certificatePem = certificate,
      keyPem = key,
      context = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(certificate))
        ..usePrivateKeyBytes(utf8.encode(key)),
      fingerprint = fingerprintOf(
        CryptoUtils.getBytesFromPEMString(certificate),
      );

  factory ViewerCertificate.create() {
    final pair = CryptoUtils.generateEcKeyPair();
    final privateKey = pair.privateKey as ECPrivateKey;
    final request = X509Utils.generateEccCsrPem(
      {'CN': 'requests_inspector_viewer'},
      privateKey,
      pair.publicKey as ECPublicKey,
    );
    return ViewerCertificate.fromPem(
      certificate: X509Utils.generateSelfSignedCertificate(
        privateKey,
        request,
        // Phones compare the whole certificate, so its age says nothing.
        3650,
      ),
      key: CryptoUtils.encodeEcPrivateKeyToPem(privateKey),
    );
  }

  final String certificatePem;
  final String keyPem;
  final SecurityContext context;

  /// The first half of the pairing code.
  final String fingerprint;

  /// Crockford base 32: no I, L, O or U, which are easy to misread.
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  /// The first 80 bits of the SHA-256, as 16 characters. The phone calculates
  /// the same in `PairingCode.fingerprintOf`.
  static String fingerprintOf(Uint8List der) {
    var bits = BigInt.zero;
    for (final byte in sha256.convert(der).bytes.take(10)) {
      bits = (bits << 8) | BigInt.from(byte);
    }
    return [
      for (var i = 15; i >= 0; i--)
        alphabet[((bits >> (i * 5)) & BigInt.from(31)).toInt()],
    ].join();
  }
}
