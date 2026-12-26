"""Run a foreground client with a temporary kernelspec for this checkout."""

import subprocess
import sys
import tempfile
from pathlib import Path

from live import stage


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit('usage: python3 -B tests/checkout.py CLIENT [ARGS ...]')
    with tempfile.TemporaryDirectory() as tmp:
        stage(None, Path(tmp).resolve())
        raise SystemExit(subprocess.call(sys.argv[1:]))
