#!/usr/bin/env bash
# Real curl, disposable curl configuration, and loopback-only destinations.
source "$(dirname "$0")/../helpers/common.bash"

if ! command -v python3 >/dev/null 2>&1; then
  skip "transfer security" "requires python3 for a loopback server"
  exit 0
fi

python3 - "$AIUSAGE_DIR" <<'PY'
import http.server
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

repo = Path(sys.argv[1])
requests = []
payload = b'#!/usr/bin/env bash\nVERSION="0.0.1"\n'

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        body = b'{"ok":true}' if self.path == '/usage' else payload
        if self.path == '/release':
            body = b'{"tag_name":"v0.0.1"}'
        if self.path == '/ambient':
            body = b'ambient payload\n'
        self.send_response(200)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

with tempfile.TemporaryDirectory() as root:
    root = Path(root)
    server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        url = 'http://127.0.0.1:' + str(server.server_port)
        env = dict(os.environ, HOME=str(root), CURL_HOME=str(root),
                   XDG_CONFIG_HOME=str(root), NO_PROXY='127.0.0.1', no_proxy='127.0.0.1')
        (root / '.curlrc').write_text('url = "' + url + '/ambient"\n')
        command = '''source "$1"; http_json "$2/usage" "" "Authorization: Bearer fixture";
[[ "$HTTP_STATUS" == 200 && "$HTTP_BODY" == '{"ok":true}' ]]'''
        checks = [
            ('HTTP credentials', ['bash', '-euc', command, 'test', str(repo / 'aiusage'), url], ['/usage']),
            ('installer payload', ['sh', str(repo / 'install.sh'), '--source', url + '/aiusage',
                                   '--dir', str(root / 'bin'), '--no-path-update'], ['/aiusage']),
        ]
        installed = root / 'update' / 'aiusage'
        installed.parent.mkdir()
        source = re.sub(r'^VERSION="[^"]*"', 'VERSION="0.0.0"', (repo / 'aiusage').read_text(), count=1, flags=re.M)
        source = source.replace('https://api.github.com/repos/frittlechasm/aiusage/releases/latest', url + '/release')
        source = source.replace('https://raw.githubusercontent.com/frittlechasm/aiusage', url)
        installed.write_text(source)
        checks.append(('updater metadata and payload', ['bash', str(installed), 'update'],
                       ['/release', '/v0.0.1/aiusage']))
        failed = False
        for name, args, expected in checks:
            requests.clear()
            result = subprocess.run(args, env=env, capture_output=True)
            target = root / 'bin' / 'aiusage' if name == 'installer payload' else installed
            valid_payload = name == 'HTTP credentials' or target.read_bytes() == payload
            ok = result.returncode == 0 and requests == expected and valid_payload
            print(('PASS ' if ok else 'FAIL ') + 'curl config: ' + name)
            failed |= not ok
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
sys.exit(int(failed))
PY
exit "$?"
