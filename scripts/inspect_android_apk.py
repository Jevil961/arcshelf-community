"""Inspect the final host APK, including the compiled trust anchor, without third-party dependencies."""
import argparse
import hashlib
import json
import zipfile
from pathlib import Path

def inspect(apk: Path, abi: str, public_key: str, certificate: str) -> dict:
    with zipfile.ZipFile(apk) as package:
        names = package.namelist()
        actual = {n.split('/')[1] for n in names if n.startswith('lib/') and n.endswith('/libapp.so')}
        if actual != {abi}:
            raise ValueError(f'Unexpected Flutter architectures: {sorted(actual)}')
        if any('python' in n.lower() or 'source_catalog' in n.lower() or n.endswith('.apk') for n in names):
            raise ValueError('The community host must contain no bundled Python engines, catalogs or plugin APKs')
        aot = package.read(f'lib/{abi}/libapp.so')
        for anchor in (public_key, certificate):
            if anchor.encode('ascii') not in aot:
                raise ValueError('Final AOT image is missing a required update trust anchor')
        if any(marker in aot for marker in (b'app.huamucang.top', b'/api/v1/', b'ARCSHELF-APK-MARKET-V1')):
            raise ValueError('Removed private-service contract found in community AOT image')
        for asset in ('assets/flutter_assets/assets/licenses/ArcShelf-Noncommercial-1.0.0.txt',
                      'assets/flutter_assets/assets/licenses/ArcShelf-MIT-through-3.0.4.txt'):
            if asset not in names:
                raise ValueError('App or historical license notice is missing from final APK')
        if not any(b'Lorg/mozilla/javascript/jdk18/VMBridge_jdk18;' in package.read(name)
                   for name in names if name.startswith('classes') and name.endswith('.dex')):
            raise ValueError('The optimized APK is missing the reflective JavaScript VM bridge')
    with apk.open('rb') as stream:
        digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    return {'apk_size': apk.stat().st_size, 'apk_sha256': digest,
            'architecture': abi, 'source_free': True, 'isolated_js_bridge_present': True,
            'aot_update_key_present': True, 'aot_certificate_pin_present': True}

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('apk', type=Path)
    parser.add_argument('--abi', required=True)
    parser.add_argument('--public-key', required=True)
    parser.add_argument('--certificate', required=True)
    args = parser.parse_args()
    print(json.dumps(inspect(args.apk, args.abi, args.public_key, args.certificate), ensure_ascii=False))
