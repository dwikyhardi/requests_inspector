import 'package:requests_inspector_viewer/src/pairing.dart';
import 'package:test/test.dart';

void main() {
  const fingerprint = '0123456789ABCDEF';
  late DateTime now;
  late Pairing pairing;

  String secret() => pairing.code.split('-').last;
  String wrongSecret() => secret() == '0000' ? '1111' : '0000';

  setUp(() {
    now = DateTime(2030);
    pairing = Pairing(fingerprint, now: () => now);
  });

  test('the code starts with the fingerprint of the certificate', () {
    expect(pairing.code, startsWith('0123-4567-89AB-CDEF-'));
    expect(pairing.code, hasLength(24));
  });

  test('several phones can use the code while it is valid', () {
    expect(pairing.check(secret()), PairingResult.accepted);
    expect(pairing.check(secret()), PairingResult.accepted);
  });

  test('the code expires', () {
    now = now.add(Pairing.lifetime);
    expect(pairing.isOpen, isFalse);
    expect(pairing.check(secret()), PairingResult.expired);
  });

  test('wrong tries lock pairing, also for the right code', () {
    for (var i = 0; i < Pairing.maxWrongTries; i++) {
      expect(pairing.check(wrongSecret()), PairingResult.wrong);
    }
    expect(pairing.isLocked, isTrue);
    expect(pairing.check(secret()), PairingResult.locked);
  });

  test('a new code replaces the old one and unlocks pairing', () {
    final old = secret();
    while (secret() == old) {
      pairing.renew();
    }
    expect(pairing.check(old), PairingResult.wrong);
    expect(pairing.check(secret()), PairingResult.accepted);
  });

  test('anything but the right text is wrong', () {
    expect(pairing.check(null), PairingResult.wrong);
    expect(pairing.check(1234), PairingResult.wrong);
  });
}
