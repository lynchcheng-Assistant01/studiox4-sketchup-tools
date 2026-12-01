"""Build the release RBZs using only Python's standard library."""
import argparse
from datetime import date
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]

def package(source, name, output, release_date):
    slug = 'studiox4_' + name
    loader = source / (slug + '.rb')
    runtime = source / slug
    version = re.search(r"^\s*VERSION\s*=\s*'([0-9.]+)'", (runtime / 'main.rb').read_text(encoding='utf-8'), re.M)
    if not version or not re.search(r"ext\.version\s*=\s*'" + re.escape(version[1]) + "'", loader.read_text(encoding='utf-8')):
        raise ValueError(f'{slug}: loader and runtime versions differ')
    files = {path.relative_to(source).as_posix(): path for path in [loader, *sorted(runtime.rglob('*.rb'))]}
    if name == 'face_tiles':
        files[slug + '/LICENSE.txt'] = source / 'LICENSE.txt'
    destination = output / (slug.replace('_', '-') + '-v' + version[1] + '.rbz')
    timestamp = (release_date.year, release_date.month, release_date.day, 0, 0, 0)
    with zipfile.ZipFile(destination, 'w') as archive:
        for archive_path, path in files.items():
            info = zipfile.ZipInfo(archive_path, timestamp)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, path.read_bytes())
    return destination

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--date', required=True, type=date.fromisoformat, help='YYYY-MM-DD')
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--face-tiles', type=Path, help='Optional studiox4-face-tiles source checkout')
    args = parser.parse_args()
    args.output.mkdir(exist_ok=True, parents=True)
    sources = {name: ROOT / 'extensions' / name for name in ('fillet', 'louvres', 'tubes')}
    if args.face_tiles:
        sources['face_tiles'] = args.face_tiles
    for plugin, directory in sources.items():
        print(package(directory, plugin, args.output, args.date))
