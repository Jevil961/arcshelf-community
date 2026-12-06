"""Sign a community update with a separate workstation-protected Ed25519 key."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from windows_dpapi import unprotect

MAGIC = b'ARCSHELF-COMMUNITY-UPDATE-KEY-V1\0'
FIELDS = ('payload_version', 'enabled', 'version_code', 'version_name', 'force_update',
          'download_url', 'changelog', 'apk_sha256', 'apk_size')

def payload(info: dict) -> bytes:
    result = bytearray(b'ARCSHELF-UPDATE-V2\0')
    for field in FIELDS:
        value = info[field]
        text = ('1' if value else '0') if isinstance(value, bool) else str(value)
        raw = text.encode('utf-8')
        result.extend(f'{field}={len(raw)}:'.encode('ascii') + raw + b'\0')
    return bytes(result)

def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('apk', type=Path)
    parser.add_argument('--key-dpapi', type=Path, required=True)
    parser.add_argument('--url', required=True)
    parser.add_argument('--changelog-file', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=Path('app-update.json'))
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    if args.key_dpapi.resolve().is_relative_to(root):
        raise ValueError('Update private keys must stay outside the repository')
    if not args.url.startswith('https://'):
        raise ValueError('Update assets must use public HTTPS')
    protected = args.key_dpapi.read_bytes()
    if not protected.startswith(MAGIC):
        raise ValueError('Unexpected update key format; never replace a missing key')
    key = Ed25519PrivateKey.from_private_bytes(unprotect(protected[len(MAGIC):]))
    key_id, expected = (root / 'config/update-public-key.txt').read_text('utf-8').strip().split(':', 1)
    actual = base64.b64encode(key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)).decode()
    if expected != actual:
        raise ValueError('Update private key differs from the published trust anchor')
    record = json.loads(Path(str(args.apk) + '.release.json').read_text('utf-8-sig'))
    with args.apk.open('rb') as stream:
        digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    if digest != record['apk_sha256'] or args.apk.stat().st_size != record['apk_size'] or record['package_name'] != 'com.arcshelf.community':
        raise ValueError('APK differs from its release verification record')
    info = dict(payload_version=2, enabled=True, version_code=record['version_code'], version_name=record['version_name'],
                force_update=False, download_url=args.url, changelog=args.changelog_file.read_text('utf-8-sig').strip(),
                apk_sha256=digest, apk_size=record['apk_size'], signature_alg='ed25519', key_id=key_id)
    info['signature'] = base64.b64encode(key.sign(payload(info))).decode()
    key.public_key().verify(base64.b64decode(info['signature']), payload(info))
    # This channel distributes one ARM64 APK. A plain signed envelope also works
    # on Android emulators which execute ARM64 via translation.
    args.output.write_text(json.dumps(info, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(f'Update manifest verified and signed: {args.output}')

if __name__ == '__main__':
    main()
