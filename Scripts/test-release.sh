#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# AppKit tests share the application, event loop and window server.
# Keep compilation outside the timeout for executing the test suite.
swift test -c release list > /dev/null
python3 - <<'PY'
import os
import signal
import subprocess
import sys

with subprocess.Popen(
    ["swift", "test", "-c", "release", "--skip-build", "--no-parallel"],
    env=dict(os.environ, NSUnbufferedIO="YES"),
    start_new_session=True,
) as tests:
    try:
        sys.exit(tests.wait(timeout=120))
    except subprocess.TimeoutExpired:
        print("Release tests exceeded two minutes. Check the last test above.", file=sys.stderr)
        os.killpg(tests.pid, signal.SIGKILL)
        sys.exit(1)
PY
