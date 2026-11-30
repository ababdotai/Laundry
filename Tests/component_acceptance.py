"""Exercise the release installer's failed download, persisted Range resume and offline inference."""
import argparse
import http.server
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('app', type=Path)
    ap.add_argument('pack', type=Path)
    args = ap.parse_args()
    source = args.app.resolve()/'Contents/Resources/AIComponents.json'
    manifest = json.loads(source.read_text())
    engine = manifest['runtime']['name']
    interrupted = False
    resumed = False

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            nonlocal interrupted, resumed
            name = self.path.lstrip('/')
            if '/' in name or name.startswith('.'):
                self.send_error(404)
                return
            # This host mirrors the engine as 8 MiB GitHub assets; model files use whole assets.
            if name == engine:
                self.send_error(404)
                return
            piece = re.fullmatch(re.escape(engine) + r'\.p(\d+)', name)
            path = args.pack/(engine if piece else name)
            if not path.is_file():
                self.send_error(404)
                return
            start = int(piece[1]) * (8 << 20) if piece else 0
            size = min(8 << 20, path.stat().st_size - start) if piece else path.stat().st_size
            match = re.fullmatch(r'bytes=(\d+)-', self.headers.get('Range', ''))
            offset = int(match[1]) if match else 0
            self.send_response(206 if offset else 200)
            self.send_header('Content-Length', str(size-offset))
            if offset: self.send_header('Content-Range', f'bytes {offset}-{size-1}/{size}')
            self.end_headers()
            with path.open('rb') as file:
                file.seek(start + offset)
                if name == engine + '.p000' and not interrupted:
                    self.wfile.write(file.read(1 << 20))
                    self.wfile.flush()
                    interrupted = True
                    self.connection.shutdown(socket.SHUT_RDWR)
                    return
                if name == engine + '.p000' and offset == 1 << 20: resumed = True
                remaining = size - offset
                while remaining:
                    block = file.read(min(remaining, 1 << 20))
                    self.wfile.write(block)
                    remaining -= len(block)

        def log_message(self, *_):
            pass

    with tempfile.TemporaryDirectory() as directory, http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        d = Path(directory)
        manifest['baseURL'] = f'http://127.0.0.1:{server.server_port}/'
        fixture = d/'manifest.json'
        fixture.write_text(json.dumps(manifest))
        env = dict(os.environ, LAUNDRY_TEST_MANIFEST=str(fixture), LAUNDRY_TEST_SUPPORT=str(d/'support'))
        env.pop('LAUNDRY_TEST_PACK', None)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        cmd = ['swift', 'test', '--filter', 'AIInstallerTests.testPackagedReleaseWhenRequested']
        try:
            first = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True)
            assert first.returncode and interrupted and not (d/'support'/manifest['id']).exists()
            subprocess.run(cmd, cwd=ROOT, env=env, check=True)
            assert resumed, 'Retry did not request the persisted byte offset'
        finally:
            server.shutdown()
            thread.join()
        proof_env = dict(os.environ, LAUNDRY_TEST_APP=str(args.app.resolve()),
                         LAUNDRY_TEST_AI=str(d/'support'/manifest['id']))
        subprocess.run(['/usr/bin/sandbox-exec', '-p', '(version 1)(allow default)(deny network*)',
                        str(ROOT/'.venv/bin/python'), '-B', str(ROOT/'Tests/model_acceptance.py')], env=proof_env, check=True)
        print('PASS interrupted transfer, verified resume, atomic installation, offline inference')


if __name__ == '__main__':
    main()
