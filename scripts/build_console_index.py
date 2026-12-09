"""Combine Console product definitions with trusted official release metadata."""
import argparse
import json
from pathlib import Path
import re
import subprocess
from tempfile import NamedTemporaryFile

from build_release_index import OWNER, ROOT, VERSION, require

REPOSITORIES = {f'{OWNER}/{name}' for name in ('studiox4-sketchup-tools', 'studiox4-face-tiles', 'studiox4-render-downloads')}
PRODUCT_KEYS = {'id', 'name', 'registered_name', 'loader', 'repo', 'purpose', 'platforms', 'min_sketchup'}
MAX_ASSET_BYTES = 64 * 1024 * 1024


def product_asset(product, release):
    slug = product['loader'].replace('_', '-')
    pattern = (r'StudioX4-OpenAI-Render-[1-9][0-9]*\.(?:0|[1-9][0-9]*)-mac-windows\.rbz' if product['id'] == 'renderer'
               else re.escape(slug) + '-v' + VERSION + r'\.rbz')
    assets = [item for item in release['assets'] if re.fullmatch(pattern, item['name'])]
    require(len(assets) == 1, f"{product['id']}: expected exactly one official asset")
    asset = assets[0]
    expected_url = f"https://github.com/{product['repo']}/releases/download/{release['tag_name']}/{asset['name']}"
    require(asset['state'] == 'uploaded' and type(asset['size']) is int
            and 1 <= asset['size'] <= MAX_ASSET_BYTES
            and re.fullmatch(r'sha256:[0-9a-f]{64}', asset['digest'])
            and asset['browser_download_url'] == expected_url,
            f"{product['id']}: invalid official asset metadata")
    return asset['name']


def console_index(products, releases):
    require(isinstance(products, list) and products and products[0]['id'] == 'renderer',
            'The first product must be Renderer.')
    require(set(releases) == REPOSITORIES, 'Unexpected official release repositories.')
    for field in ('id', 'loader', 'registered_name'):
        require(len({product[field] for product in products}) == len(products),
                f'Duplicate product {field}.')
    matches = set()
    for product in products:
        require(set(product) == PRODUCT_KEYS and product['repo'] in REPOSITORIES
                and product['id'] != 'console' and re.fullmatch(r'[a-z][a-z0-9_]*', product['id'])
                and product['loader'] != 'studiox4_console'
                and re.fullmatch(r'(?:studiox4|x4)_[a-z0-9][a-z0-9_]*', product['loader'])
                and all(isinstance(product[field], str) and product[field].strip()
                        for field in ('name', 'registered_name', 'purpose'))
                and isinstance(product['platforms'], list) and product['platforms']
                and set(product['platforms']) <= {'mac', 'windows'}
                and len(set(product['platforms'])) == len(product['platforms'])
                and type(product['min_sketchup']) is int and 2017 <= product['min_sketchup'] <= 9999,
                f"Invalid product definition: {product['id']}")
        release = releases[product['repo']]
        require(release['draft'] is False and release['prerelease'] is False,
                f"{product['repo']}: expected public production metadata.")
        key = (product['repo'], product_asset(product, release))
        require(key not in matches, f"{product['id']}: duplicate downloadable asset.")
        matches.add(key)
    index = {'schema': 2, 'products': products, 'releases': releases}
    verify_client_schema(index)
    return index


def verify_client_schema(index):
    # The shipped parser owns stable IDs, loader names, and registered names.
    client = ROOT / 'extensions/tubes/studiox4_tubes/update_service.rb'
    validator = 'StudioX4::ExtensionConsole::Service.allocate.send(:parse_catalog, STDIN.read, legacy: false)'
    result = subprocess.run(['ruby', '-E', 'UTF-8:UTF-8', '-r', str(client), '-e', validator],
                            input=json.dumps(index, ensure_ascii=False), text=True,
                            capture_output=True, timeout=10)
    require(result.returncode == 0, 'The Ruby client rejected the Console index. Check product identities and metadata.')


def write_index(index, path):
    data = json.dumps(index, ensure_ascii=False, indent=2) + '\n'
    require(len(data.encode('utf-8')) <= 512 * 1024, 'Index exceeds the client response limit.')
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(mode='w', encoding='utf-8', dir=path.parent, delete=False) as temporary:
        temporary.write(data)
        pending = Path(temporary.name)
    pending.chmod(0o644)
    pending.replace(path)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--products', type=Path, default=ROOT / 'catalog/product-definitions.json')
    parser.add_argument('--releases', type=Path, default=ROOT / 'catalog/releases.json')
    parser.add_argument('--output', type=Path, default=ROOT / 'catalog/console-v2.json')
    options = parser.parse_args()
    definitions = json.loads(options.products.read_text(encoding='utf-8'))
    metadata = json.loads(options.releases.read_text(encoding='utf-8'))
    write_index(console_index(definitions, metadata['releases']), options.output)
