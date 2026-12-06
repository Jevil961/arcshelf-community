from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_public_repository import path_issues, secret_issues


class PublicationGuardTest(unittest.TestCase):
    def test_blocks_generated_and_private_material(self):
        for path in ['data/books.db', 'android/local.properties', '.env',
                     '.runtime/log.txt', 'docs/PUBLICATION-AUDIT.md',
                     'lib/secret.jks', 'assets/key.pem',
                     'scripts/secrets.dpapi', 'docs/library.epub', 'build/cache.dart']:
            self.assertTrue(path_issues(path, b'placeholder'), path)

    def test_public_key_and_source_are_not_secrets(self):
        text = b'community-2026:NYGB/vixR1lLMmigd0dIi/QGYPiCzaHc9b02O6Z++YQ='
        self.assertEqual(secret_issues(text), [])
        self.assertEqual(path_issues('config/update-public-key.txt', text), [])
        self.assertEqual(path_issues('lib/main.dart', b'void main() {}'), [])

    def test_detects_private_key_and_token_without_returning_values(self):
        synthetic = ('gh' + 'p_' + 'a' * 36).encode()
        self.assertEqual(secret_issues(synthetic), ['github-token'])
        key_marker = ('-----BEGIN ' + 'PRIVATE KEY-----').encode()
        self.assertEqual(secret_issues(key_marker), ['private-key'])

    def test_blocks_unknown_assets_and_nul_in_source(self):
        self.assertTrue(path_issues('assets/unreviewed.png', b'PNG'))
        icon = (Path(__file__).resolve().parents[2] / 'test/fixtures/plugin_icon.png').read_bytes()
        self.assertEqual(path_issues('test/fixtures/plugin_icon.png', icon), [])
        self.assertTrue(path_issues('android/app/src/main/res/mipmap-mdpi/ic_launcher.png', icon))
        self.assertIn('binary-in-text-file', path_issues('lib/hidden.dart', b'a\0b'))


if __name__ == '__main__':
    unittest.main()
