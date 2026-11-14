#!/usr/bin/env bash
# Fixed ciphertext generated independently with hashlib PBKDF2 and libcrypto AES.
source "$(dirname "$0")/../helpers/common.bash"
if ! command -v python3 >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1; then
  skip "Chromium decryption" "requires optional python3 and openssl"
  exit 0
fi

python3 - "$AIUSAGE_SCRIPT" <<'PY'
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text().split("<<'PYEOF'\n", 1)[1].split('\nPYEOF', 1)[0]
fixtures = [
    ('Darwin', '763130d116f041d0dde936f9b67bef6886dacffc8337714a2e71c0e2ceb93edf1a2946'),  # pragma: allowlist secret (synthetic ciphertext fixture)
    ('Darwin', '76313090d0297ea1f7fcd4b0ad56737884d5ff77901115c78426bcc84e949fe5293a68c70779e5b4ca49d473297e61fcd8b9a3d89267ff18578092e13dfffde187efc2'),  # pragma: allowlist secret (synthetic ciphertext fixture)
    ('Linux', '7631303bd6d74f1a382dfbce72b03fcfd6f7a6270439f7229c1602e4869b892e394141'),  # pragma: allowlist secret (synthetic ciphertext fixture)
]
original_popen = subprocess.Popen
password = b'fixture-storage-password'
keys = [hashlib.pbkdf2_hmac('sha1', password, b'saltysalt', 1003, 16).hex()]
exposed = []

def checked_popen(args, **kwargs):
    exposed.append(any(value in arg for value in keys + [password.decode()] for arg in args))
    return original_popen(args, **kwargs)

subprocess.Popen = checked_popen
failed = False
with tempfile.TemporaryDirectory() as home:
    # An empty synthetic HOME prevents all browser/Keychain lookups. Inject the
    # password at the function boundary after loading the actual embedded code.
    for os_name, fixture in fixtures:
        if os_name == 'Darwin' and sys.platform != 'darwin':
            print('SKIP Chromium fixture: Darwin requires CommonCrypto')
            continue
        sys.argv = ['cookie-test', os_name, home]
        namespace = {'__name__': '__main__'}
        try:
            exec(source, namespace)
        except SystemExit:
            pass
        namespace['get_keychain_password'] = lambda service: password
        output = namespace['decrypt'](fixture, 'fixture-service')
        ok = output == 'fixture-cursor-session'
        print(('PASS ' if ok else 'FAIL ') + 'Chromium fixture: ' + os_name)
        failed |= not ok
        if os_name == 'Darwin' and fixture == fixtures[0][1]:
            malformed = [b'', b'x', bytes.fromhex(fixture)[3:-1],
                         bytes.fromhex('d116f041d0dde936f9b67bef6886dacf233bb506fe4b1c3da6c8f98a80aa31e2'),  # pragma: allowlist secret (synthetic ciphertext fixture)
                         bytes.fromhex('0715afb5f8125a382a1915f58b2bf3c04d6597b027d9fae5942d4549b4c9273c')]  # pragma: allowlist secret (synthetic ciphertext fixture)
            for ciphertext in malformed:
                output = namespace['decrypt']((b'v10' + ciphertext).hex(), 'fixture-service')
                ok = output is None
                print(('PASS ' if ok else 'FAIL ') + 'Chromium fixture: malformed ciphertext rejected')
                failed |= not ok
        if os_name == 'Linux':
            output = namespace['decrypt']('763131' + fixture[6:], 'fixture-service')
            ok = output is None and namespace['LOCKED']
            print(('PASS ' if ok else 'FAIL ') + 'Chromium fixture: Linux v11 stays locked')
            failed |= not ok
    ok = not any(exposed)
    print(('PASS ' if ok else 'FAIL ') + 'Chromium decryption: no sensitive argv')
    failed |= not ok
sys.exit(int(failed))
PY
exit "$?"
