import 'package:arcshelf/services/trusted_key_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const keyId = 'release-2026-07';
  const publicKey = 'hoEcG850T/1LHGmsn+FURhtlUEktEK6fjriG/eGXSGw=';

  test('parses shell-safe key set used by release builds', () {
    expect(parseTrustedEd25519Keys('$keyId:$publicKey'), const {
      keyId: publicKey,
    });
  });

  test('recovers the unquoted map emitted by affected PowerShell builds', () {
    expect(parseTrustedEd25519Keys('{$keyId:$publicKey}'), const {
      keyId: publicKey,
    });
  });

  test('continues to accept valid JSON and rejects malformed key bytes', () {
    expect(parseTrustedEd25519Keys('{"$keyId":"$publicKey"}'), const {
      keyId: publicKey,
    });
    expect(parseTrustedEd25519Keys('$keyId:not-base64'), isEmpty);
    expect(parseTrustedEd25519Keys('bad key:$publicKey'), isEmpty);
  });
}
