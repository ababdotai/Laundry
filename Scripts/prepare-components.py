"""Build immutable, checksum-pinned AI assets from the locked developer environment."""
import argparse
import csv
import gzip
import hashlib
import importlib.metadata
import json
import shutil
import sys
import sysconfig
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Installed wheel RECORDs include native libraries, package data and license notices.
WHEELS = """mlx mlx-metal mlx-vlm transformers numpy pillow tokenizers safetensors
huggingface-hub typing-extensions regex filelock fsspec packaging pyyaml tqdm
jinja2 markupsafe requests httpx httpx2 httpcore httpcore2 h11 anyio idna certifi
charset-normalizer urllib3 click typer shellingham rich markdown-it-py mdurl pygments
annotated-doc hf-xet sentencepiece truststore""".split()
PART_SIZE = 128 * 1024 * 1024


def copy_wheels(wheels, target):
    site = Path(sysconfig.get_path('purelib')).resolve()
    for wheel in wheels:
        dist = importlib.metadata.distribution(wheel)
        for entry in csv.reader(dist.read_text('RECORD').splitlines()):
            file = (site/entry[0]).resolve()
            if not file.is_relative_to(site) or not file.is_file() or file.suffix == '.pyc':
                continue
            dest = target/file.relative_to(site)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(file, dest)


def stage_runtime(runtime):
    base = Path(sys.base_prefix)
    std = Path('lib/python3.13')
    (runtime/'bin').mkdir(parents=True)
    shutil.copy2(base/'bin/python3.13', runtime/'bin')
    shutil.copytree(base/std, runtime/std, ignore=shutil.ignore_patterns(
        'site-packages', '__pycache__', '*.pyc', 'test', 'tests', 'idlelib', 'tkinter', 'turtledemo', 'ensurepip'))
    for file in [*base.glob('lib/libpython*.dylib'), *base.glob('LICENSE*')]:
        shutil.copy2(file, runtime/file.relative_to(base))
    target = runtime/std/'site-packages'
    copy_wheels(WHEELS, target)
    # Upstream's top-level initializer eagerly imports its audio, generation and server
    # front ends. Decider imports the Qwen model submodules directly.
    (target/'mlx_vlm/__init__.py').write_text(
        '"""Laundry text-inference build of mlx-vlm. Upstream notices are in dist-info."""\n')


def pack_runtime(runtime, archive):
    def normalize(info):
        info.uid = info.gid = 0
        info.uname = info.gname = ''
        info.mtime = 0
        return info
    with archive.open('wb') as dst, gzip.GzipFile(filename='', fileobj=dst, mode='wb', mtime=0, compresslevel=1) as gz:
        with tarfile.open(fileobj=gz, mode='w|') as tar:
            tar.add(runtime, arcname='Runtime', filter=normalize)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('stage', type=Path)
    p.add_argument('assets', type=Path)
    p.add_argument('--base-url')
    args = p.parse_args()
    args.assets.mkdir(parents=True, exist_ok=True)
    runtime = args.stage/'Runtime'
    stage_runtime(runtime)
    archive = args.assets/'engine-arm64.tar.gz'
    pack_runtime(runtime, archive)
    with archive.open('rb') as file:
        engine = dict(name=archive.name, size=archive.stat().st_size, sha256=hashlib.file_digest(file, 'sha256').hexdigest())
    model = []
    root = ROOT/'.local/Model'
    for path in sorted(root.rglob('*')):
        if not path.is_file() or path.name.startswith('.'):
            continue
        name = path.relative_to(root).as_posix()
        parts = []
        digest = hashlib.sha256()
        with path.open('rb') as file:
            while block := file.read(PART_SIZE):
                dest = args.assets/f'model-{len(model):02d}-{len(parts):03d}.part'
                dest.write_bytes(block)
                parts.append(dict(name=dest.name, size=len(block), sha256=hashlib.sha256(block).hexdigest()))
                digest.update(block)
        model.append(dict(path=name, sha256=digest.hexdigest(), parts=parts))
    identity = hashlib.sha256(json.dumps([engine, model],sort_keys=True).encode()).hexdigest()[:16]
    component_id = 'flash13-arm64-' + identity
    base_url = args.base_url.replace('{id}', component_id) if args.base_url else None
    manifest = dict(id=component_id, runtime=engine, model=model, baseURL=base_url)
    (args.stage/'AIComponents.json').write_text(json.dumps(manifest, indent=2)+'\n')
    print('Prepared',manifest['id'],flush=True)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--office-libraries':
        # These readers/writers ship with the app so existing offline AI installations work.
        copy_wheels(('python-docx', 'python-pptx', 'openpyxl', 'et-xmlfile', 'xlsxwriter', 'lxml'), Path(sys.argv[2]))
    else:
        main()
