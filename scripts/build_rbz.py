"""Build the release RBZs using only Python's standard library."""
import argparse
from datetime import date
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CANONICAL_RUNTIME = ROOT / 'extensions/tubes/studiox4_tubes'

UPDATE_FILES = ('update_entry.rb', 'update_service.rb', 'update_panel.rb', 'catalog.svg', 'catalog_24.png', 'catalog_32.png')
FAMILY = ('fillet', 'louvres', 'tubes')
MODELING = ('shell', 'slicer', 'bezier_line', 'material_replacer', 'solid_inspector')
RESOURCE_TYPES = {'.rb', '.png', '.svg', '.pdf', '.html', '.css', '.js', '.json'}
VERSION = r"'([0-9]+\.[0-9]+\.[0-9]+)'"


def plugin_slug(name):
    return ('x4_' if name in MODELING else 'studiox4_') + name


def sync_updater(runtimes, write=False):
    # The tube runtime owns the catalog copied into each standalone RBZ.
    for filename in UPDATE_FILES:
        reference = (CANONICAL_RUNTIME / filename).read_bytes()
        for runtime in runtimes:
            target = runtime / filename
            if target.is_file() and target.read_bytes() == reference:
                continue
            if not write:
                raise ValueError(f'{target}: update center differs; run the build with --sync-updater')
            target.write_bytes(reference)


def package(source, name, output, release_date):
    slug = plugin_slug(name)
    loader = source / (slug + '.rb')
    runtime = source / slug
    loader_text = loader.read_text(encoding='utf-8')
    main = (runtime / 'main.rb').read_text(encoding='utf-8')
    version = re.search(r'^\s*(?:ext|extension)\.version\s*=\s*' + VERSION, loader_text, re.M)
    if version is None and re.search(r'^\s*extension\.version\s*=\s*VERSION\s*$', loader_text, re.M):
        version = re.search(r'^\s*VERSION\s*=\s*' + VERSION, loader_text, re.M)
    runtime_version = re.search(r'^\s*VERSION\s*=\s*' + VERSION, main, re.M)
    if not version or (runtime_version and version[1] != runtime_version[1]) or (name in (*FAMILY, 'face_tiles') and not runtime_version):
        raise ValueError(f'{slug}: loader and runtime versions differ')
    files = {loader.name: loader}
    for path in sorted(runtime.rglob('*')):
        relative = path.relative_to(source)
        if any(part.startswith('.') for part in relative.parts) or path.is_dir():
            continue
        if path.is_symlink() or path.suffix.lower() not in RESOURCE_TYPES:
            raise ValueError(f'{slug}: unexpected resource {relative}')
        files[relative.as_posix()] = path
    if name == 'face_tiles':
        files[slug + '/LICENSE.txt'] = source / 'LICENSE.txt'
    if name == 'console':
        for filename in UPDATE_FILES:
            files[f'{slug}/{filename}'] = CANONICAL_RUNTIME / filename
    if len({p.casefold() for p in files}) != len(files):
        raise ValueError(f'{slug}: case-insensitive filename collision')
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
    parser.add_argument('--modeling', type=Path, help='Optional X4_SketchUp source directory for the five new tools')
    parser.add_argument('--renderer', type=Path, help='Optional renderer source checkout to verify or synchronize before its separate build')
    parser.add_argument('--sync-updater', action='store_true',
                        help='Copy the reference update center into the selected source trees before building')
    parser.add_argument('--console-only', action='store_true', help='Build the standalone StudioX4 Console RBZ')
    args = parser.parse_args()
    if args.console_only and (args.face_tiles or args.modeling or args.renderer or args.sync_updater):
        parser.error('--console-only builds the standalone package directly from the shared source')
    args.output.mkdir(exist_ok=True, parents=True)
    if args.console_only:
        print(package(ROOT / 'extensions/console', 'console', args.output, args.date))
        raise SystemExit(0)
    sources = {name: ROOT / 'extensions' / name for name in FAMILY}
    if args.face_tiles:
        sources['face_tiles'] = args.face_tiles
    if args.modeling:
        sources.update({name: args.modeling / 'extensions' for name in MODELING})
    runtimes = [source / plugin_slug(name) for name, source in sources.items()]
    if args.renderer:
        runtimes.append(args.renderer / 'extension' / 'studiox4_openai_render')
    sync_updater(runtimes, write=args.sync_updater)
    for plugin, directory in sources.items():
        print(package(directory, plugin, args.output, args.date))
