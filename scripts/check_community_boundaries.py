"""Release boundary checks: public client only, no built-in content or private services."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]

def check() -> None:
    forbidden = [
        'lib/pro', 'lib/stores/auth_store.dart', 'lib/services/source_catalog_service.dart',
        'lib/screens/login_screen.dart', 'lib/screens/plans_screen.dart',
        'android/app/src/main/python', 'android/app/src/legacy', 'deploy_server',
        'lib/core/api_client.dart', 'lib/services/api_service.dart', 'lib/models/user.dart',
        'lib/services/online_content_trust.dart', 'lib/widgets/account_access.dart',
        'repository.json', 'index.community.json',
    ]
    for relative in forbidden:
        candidate = ROOT / relative
        if candidate.is_file() or (candidate.is_dir() and any(file.is_file() for file in candidate.rglob('*'))):
            raise ValueError(f'Private/built-in implementation in community tree: {relative}')
    adapters = list((ROOT / 'lib/core/crawler/providers').glob('*.dart'))
    if [file.name for file in adapters] != ['android_plugin_provider.dart']:
        raise ValueError('Unexpected site-specific adapter')
    for file in (ROOT / 'lib').rglob('*.dart'):
        text = file.read_text('utf-8-sig')
        if re.search(r'app\.huamucang\.top|/api/v1/|UPDATE_HMAC_SECRET|ApiService|ApiClient|isLoggedIn|authGeneration|requireAccount|UserPreferences|SOURCE_CATALOG_ED25519_PUBLIC_KEYS|ARCSHELF-APK-MARKET-V1', text):
            raise ValueError(f'Private service coupling in {file.relative_to(ROOT)}')
    text = (ROOT / 'android/app/build.gradle.kts').read_text('utf-8-sig')
    if 'applicationId = "com.arcshelf.community"' not in text:
        raise ValueError('Community package identity changed')
    if any(file.suffix in {'.jks', '.keystore', '.clixml', '.dpapi', '.arcshelf-secrets'}
           for directory in ['lib', 'assets', 'config', 'android/app/src', 'plugins/sdk/src']
           for file in (ROOT / directory).rglob('*') if file.is_file()):
        raise ValueError('Signing/secret material in source assets')
    print(f'Community boundaries verified; {len(list((ROOT / "lib").rglob("*.dart")))} Dart files, no built-in sources or private backend')

if __name__ == '__main__':
    check()
