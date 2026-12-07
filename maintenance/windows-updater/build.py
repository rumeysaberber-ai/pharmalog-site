"""Build the folder-selectable Windows updater with a local Go toolchain.

Usage: python maintenance/windows-updater/build.py /path/to/go
The build and cache stay in work/. No third-party Go modules are needed.
"""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[1]
WORK = Path('/workspace/work/windows-updater-build')
OUTPUT = ROOT / 'updates/PharmaLog_Guncelleme_1.0.28_Klasor_Secimli.exe'


def main():
    go = sys.argv[1] if len(sys.argv) > 1 else 'go'
    WORK.mkdir(parents=True, exist_ok=True)
    for source in SOURCE.iterdir():
        if source.suffix == '.go' or source.name == 'go.mod':
            shutil.copyfile(source, WORK / source.name)
    assets = WORK / 'assets'
    assets.mkdir(exist_ok=True)
    shutil.copyfile(SOURCE / 'installer.ps1', assets / 'installer.ps1')
    shutil.copyfile(ROOT / 'updates/pharmalog-1.0.28.zip', assets / 'payload.zip')
    env = dict(os.environ, GOCACHE=str(WORK / 'cache'), GOPATH=str(WORK / 'gopath'), GOENV='off', GOTOOLCHAIN='local', CGO_ENABLED='0')
    result = subprocess.run([go, 'test', '-v', './...'], cwd=WORK, env=env, capture_output=True, text=True)
    (SOURCE / 'go-test-results.txt').write_text(result.stdout + result.stderr)
    print(result.stdout + result.stderr)
    result.check_returncode()
    env.update(GOOS='windows', GOARCH='amd64')
    subprocess.run([go, 'build', '-buildvcs=false', '-trimpath', '-ldflags=-s -w -H=windowsgui', '-o', str(OUTPUT), '.'], cwd=WORK, env=env, check=True)
    digest = hashlib.sha256(OUTPUT.read_bytes()).hexdigest()
    OUTPUT.with_suffix('.exe.sha256').write_text(f'{digest}  {OUTPUT.name}\n')
    print(f'Built {OUTPUT.name}: {OUTPUT.stat().st_size} bytes, SHA256 {digest}')


if __name__ == '__main__':
    main()
