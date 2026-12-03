"""Publishable Plugins index built from verified, already-published release assets."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from tempfile import NamedTemporaryFile

OWNER = 'lynchcheng-Assistant01'
ROOT = Path(__file__).resolve().parents[1]
FAMILY_SLUGS = (
    'studiox4-fillet', 'studiox4-louvres', 'studiox4-tubes', 'x4-shell', 'x4-slicer',
    'x4-bezier-line', 'x4-material-replacer', 'x4-solid-inspector',
)
VERSION = r'(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'


def require(valid, message):
    if not valid:
        raise ValueError(message)


def published(repo, tag):
    data = subprocess.check_output(['gh', 'api', f'repos/{repo}/releases/tags/{tag}'], timeout=30)
    release = json.loads(data)
    require(release['tag_name'] == tag and not release['draft'] and not release['prerelease'],
            f'{repo} {tag} is not a published production release')
    return release


def verified_assets(release, repo, patterns, files):
    output = []
    names = set()
    for pattern in patterns:
        assets = [asset for asset in release['assets'] if pattern.fullmatch(asset['name'])]
        require(len(assets) == 1, f'{repo}: expected one asset matching {pattern.pattern}')
        asset = assets[0]
        name = asset['name']
        require(name in files and name not in names, f'{repo}: unexpected asset {name}')
        path = files[name]
        expected_url = f'https://github.com/{repo}/releases/download/{release["tag_name"]}/{name}'
        checksum = 'sha256:' + sha256(path.read_bytes()).hexdigest()
        require(asset['state'] == 'uploaded' and asset['size'] == path.stat().st_size
                and asset['digest'] == checksum and asset['browser_download_url'] == expected_url,
                f'{repo}: published data does not match {path}')
        output.append({key: asset[key] for key in ('name', 'state', 'size', 'digest', 'browser_download_url')})
        names.add(name)
    count = sum(asset['name'].lower().endswith('.rbz') for asset in release['assets'])
    require(count == len(output), f'{repo}: release contains additional RBZs')
    return output


def build(args):
    require(re.fullmatch(r'v[0-9]{4}\.[0-9]{1,2}\.[0-9]{1,2}(?:\.[0-9]+)?', args.family), 'Invalid family tag')
    require(re.fullmatch('v' + VERSION, args.tiles), 'Invalid face tiles tag')
    require(re.fullmatch(r'v[1-9][0-9]*\.(?:0|[1-9][0-9]*)', args.renderer), 'Invalid renderer tag')
    files = {p.name: p for p in args.assets.glob('*.rbz')}
    require(len(files) == 10, 'The assets directory must contain all ten approved RBZs.')
    channels = (
        ('studiox4-sketchup-tools', args.family,
         [re.compile(re.escape(slug) + '-v' + VERSION + r'\.rbz') for slug in FAMILY_SLUGS]),
        ('studiox4-face-tiles', args.tiles,
         [re.compile(re.escape(f'studiox4-face-tiles-{args.tiles}.rbz'))]),
        ('studiox4-render-downloads', args.renderer,
         [re.compile(re.escape(f'StudioX4-OpenAI-Render-{args.renderer[1:]}-mac-windows.rbz'))]),
    )
    index = {'schema': 1, 'releases': {}}
    for name, tag, patterns in channels:
        repo = f'{OWNER}/{name}'
        release = published(repo, tag)
        assets = verified_assets(release, repo, patterns, files)
        index['releases'][repo] = {'tag_name': tag, 'draft': False, 'prerelease': False,
                                   'body': release['body'], 'assets': assets}
    all_used = {asset['name'] for release in index['releases'].values() for asset in release['assets']}
    require(all_used == set(files), 'Index does not match all approved RBZs.')
    data = json.dumps(index, ensure_ascii=False, indent=2) + '\n'
    require(len(data.encode('utf-8')) <= 512 * 1024, 'Index exceeds the client response limit.')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(mode='w', encoding='utf-8', dir=args.output.parent, delete=False) as file:
        file.write(data)
        pending = Path(file.name)
    pending.chmod(0o644)
    pending.replace(args.output)
    print(f'{args.output}: ten verified assets across three published releases.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--family', required=True, help='Published family release tag')
    parser.add_argument('--tiles', required=True, help='Published face tiles release tag')
    parser.add_argument('--renderer', required=True, help='Published Renderer download release tag')
    parser.add_argument('--assets', required=True, type=Path, help='Folder containing the ten approved RBZs')
    parser.add_argument('--output', type=Path, default=ROOT / 'catalog/releases.json')
    build(parser.parse_args())
