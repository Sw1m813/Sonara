#!/usr/bin/env python3
"""Package a verified app with the repository's drag-to-install artwork."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

import dmgbuild


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    background = Path(__file__).resolve().parent.parent / 'assets/installer/dmg-background.png'
    if not (args.app / 'Contents/MacOS/Sonara').is_file():
        parser.error('Expected a built Sonara.app')
    # Cloud providers can reattach Finder metadata to app bundles. Stage outside
    # synced directories, preserving symlinks but not extended attributes.
    with tempfile.TemporaryDirectory(prefix='sonara-dmg-') as temporary:
        root = Path(temporary)
        app = root / 'Sonara.app'
        shutil.copytree(args.app, app, symlinks=True, copy_function=shutil.copyfile)
        # copyfile omits executable modes, so restore them without xattrs.
        for source in args.app.rglob('*'):
            if source.is_file() and not source.is_symlink():
                shutil.copymode(source, app / source.relative_to(args.app))
        subprocess.run(['xattr', '-cr', str(app)], check=True)
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
        image = root / 'Sonara.dmg'
        dmgbuild.build_dmg(str(image), 'Sonara', settings={
            'format': 'UDZO',
            'files': [str(app)],
            'symlinks': {'Applications': '/Applications'},
            'background': str(background),
            'window_rect': ((180, 160), (720, 460)),
            'icon_size': 96,
            'text_size': 14,
            'icon_locations': {'Sonara.app': (180, 220), 'Applications': (540, 220)},
            'show_toolbar': False,
            'show_status_bar': False,
            'show_pathbar': False,
            'show_sidebar': False,
            'default_view': 'icon-view',
        })
        subprocess.run(['hdiutil', 'verify', str(image)], check=True)
        mount = root / 'verify'
        mount.mkdir()
        subprocess.run([
            'hdiutil', 'attach', '-readonly', '-nobrowse',
            '-mountpoint', str(mount), str(image),
        ], check=True)
        try:
            # Verify the final image too: Finder styling must not add forbidden
            # metadata to the signed bundle after the staging check above.
            subprocess.run([
                'codesign', '--verify', '--deep', '--strict',
                str(mount / 'Sonara.app'),
            ], check=True)
            if (mount / 'Applications').readlink() != Path('/Applications'):
                raise RuntimeError('Invalid Applications installation shortcut')
        finally:
            subprocess.run(['hdiutil', 'detach', str(mount)], check=True)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(image, args.output)
    digest = hashlib.sha256(args.output.read_bytes()).hexdigest()
    Path(str(args.output) + '.sha256').write_text(f'{digest}  {args.output.name}\n')
    print(f'Created {args.output}')


if __name__ == '__main__':
    main()
