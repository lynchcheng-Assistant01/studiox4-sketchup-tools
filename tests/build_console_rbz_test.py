import argparse
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / 'extensions/tubes/studiox4_tubes'


class ConsoleBuildTest(unittest.TestCase):
    def test_console_only_build_has_one_loader_and_bundled_runtime(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            build = subprocess.run(
                [sys.executable, str(ROOT / 'scripts/build_rbz.py'), '--console-only',
                 '--date', '2026-12-07', '--output', directory],
                capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            archives = list(output.glob('*.rbz'))
            self.assertEqual([archive.name for archive in archives], ['studiox4-console-v1.0.0.rbz'])
            with ZipFile(archives[0]) as package:
                self.assertIsNone(package.testzip())
                names = set(package.namelist())
                self.assertEqual({name.split('/')[0] for name in names}, {'studiox4_console.rb', 'studiox4_console'})
                self.assertIn('studiox4_console/main.rb', names)
                loader = package.read('studiox4_console.rb').decode('utf-8')
                self.assertIn('StudioX4 外掛主控台', loader)
                self.assertIn('studiox4_console/main', loader)
                for name in ('update_entry.rb', 'update_service.rb', 'update_panel.rb', 'catalog.svg', 'catalog_24.png', 'catalog_32.png'):
                    self.assertEqual(package.read(f'studiox4_console/{name}'), (RUNTIME / name).read_bytes())


class ConsoleIndexTest(unittest.TestCase):
    def test_builds_the_versioned_console_catalog_from_official_assets(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / 'console-v2.json'
            original = (ROOT / 'catalog/releases.json').read_bytes()
            build = subprocess.run(
                [sys.executable, str(ROOT / 'scripts/build_console_index.py'), '--output', str(output)],
                capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            data = json.loads(output.read_text(encoding='utf-8'))
            self.assertEqual(data['schema'], 2)
            self.assertEqual(len(data['products']), 10)
            self.assertEqual(data['products'][0]['id'], 'renderer')
            self.assertEqual(data['products'][0]['registered_name'], 'StudioX4 OpenAI Render')
            self.assertEqual(data['releases'], json.loads(original)['releases'])
            self.assertEqual((ROOT / 'catalog/releases.json').read_bytes(), original)


    def test_release_builder_publishes_two_indexes_from_verified_assets(self):
        sys.path.insert(0, str(ROOT / 'scripts'))
        import build_release_index as builder

        release_fixture = json.loads((ROOT / 'catalog/releases.json').read_text())
        definitions = json.loads((ROOT / 'catalog/product-definitions.json').read_text())
        extra = dict(definitions[-1], id='future', loader='x4_future',
                     name='X4 Future', registered_name='X4 Future')
        definitions.append(extra)
        family = release_fixture['releases'][extra['repo']]
        console_name = 'studiox4-console-v1.0.0.rbz'
        family['assets'].extend([dict(name='x4-future-v1.0.0.rbz'), dict(name=console_name)])
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            for repo, release in release_fixture['releases'].items():
                for asset in release['assets']:
                    name = asset['name']
                    data = name.encode()
                    (folder / name).write_bytes(data)
                    asset.update(state='uploaded', size=len(data), digest='sha256:' + sha256(data).hexdigest(),
                                 browser_download_url=f"https://github.com/{repo}/releases/download/{release['tag_name']}/{name}")
            product_path = folder / 'definitions.json'
            product_path.write_text(json.dumps(definitions))
            options = argparse.Namespace(family='v2026.12.4', tiles='v1.12.4', renderer='v3.13',
                                         assets=folder, output=folder / 'v1.json',
                                         console_output=folder / 'v2.json', products=product_path)
            with patch.object(builder, 'published', side_effect=lambda repo, _tag: deepcopy(release_fixture['releases'][repo])):
                builder.build(options)
            legacy = json.loads(options.output.read_bytes())
            console = json.loads(options.console_output.read_bytes())
            self.assertEqual(sum(len(row['assets']) for row in legacy['releases'].values()), 10)
            self.assertEqual(len(console['products']), 11)
            self.assertIn('x4-future-v1.0.0.rbz', {item['name'] for item in console['releases'][extra['repo']]['assets']})
            for index in (legacy, console):
                self.assertNotIn(console_name, {item['name'] for item in index['releases'][extra['repo']]['assets']})
            launch_asset = next(item for item in family['assets'] if item['name'] == console_name)
            for field, wrong in [('digest', 'sha256:' + '0' * 64), ('size', -1),
                                 ('browser_download_url', 'https://example.invalid/console.rbz')]:
                with self.subTest(field=field), patch.dict(launch_asset, {field: wrong}):
                    with patch.object(builder, 'published', side_effect=lambda repo, _tag: deepcopy(release_fixture['releases'][repo])):
                        with self.assertRaisesRegex(ValueError, 'published data does not match .*studiox4-console'):
                            builder.build(options)
            family['assets'].append(dict(name='unapproved-addon-v1.0.0.rbz'))
            with patch.object(builder, 'published', side_effect=lambda repo, _tag: deepcopy(release_fixture['releases'][repo])):
                with self.assertRaisesRegex(ValueError, 'release contains additional RBZs'):
                    builder.build(options)


    def test_console_index_rejects_invalid_platforms_and_launcher_identity(self):
        sys.path.insert(0, str(ROOT / 'scripts'))
        from build_console_index import console_index

        releases = json.loads((ROOT / 'catalog/releases.json').read_bytes())['releases']
        definitions = json.loads((ROOT / 'catalog/product-definitions.json').read_bytes())
        for field, value in (('platforms', ['mac', 'mac']), ('id', 'console'),
                             ('loader', 'studiox4_console')):
            with self.subTest(field=field):
                products = deepcopy(definitions)
                products[-1][field] = value
                with self.assertRaisesRegex(ValueError, 'Invalid product definition'):
                    console_index(products, releases)


    def test_console_index_can_be_read_by_the_client_with_the_same_studiox4_identity(self):
        sys.path.insert(0, str(ROOT / 'scripts'))
        from build_console_index import console_index

        releases = json.loads((ROOT / 'catalog/releases.json').read_bytes())['releases']
        definitions = json.loads((ROOT / 'catalog/product-definitions.json').read_bytes())
        definitions[0]['registered_name'] = 'Renamed Renderer'
        with self.assertRaisesRegex(ValueError, 'Ruby client rejected'):
            console_index(definitions, releases)


if __name__ == '__main__':
    unittest.main()
