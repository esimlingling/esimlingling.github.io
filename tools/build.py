#!/usr/bin/env python3
"""Static site build entrypoint (Python 3.11+).
Validates public JSON security and delegates HTML generation to build.ps1 on Windows,
or runs pure-Python security verification on any OS.
"""
from __future__ import annotations

import pathlib
import shutil
import subprocess
import sys

from check_no_cost import check_repo

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent


def main() -> int:
    errors = check_repo(REPO_ROOT)
    if errors:
        print("BUILD ABORTED - Security validation failed:")
        for e in errors:
            print("  -", e)
        return 1

    ps = shutil.which("pwsh") or shutil.which("powershell")
    if not ps:
        print("PowerShell not found; run tools/build.ps1 on Windows.")
        return 1

    res = subprocess.run(
        [ps, "-ExecutionPolicy", "Bypass", "-File", str(REPO_ROOT / "tools" / "build.ps1")],
        check=False,
    )
    if res.returncode != 0:
        return res.returncode

    post_errors = check_repo(REPO_ROOT)
    if post_errors:
        print("POST-BUILD SECURITY CHECK FAILED:")
        for e in post_errors:
            print("  -", e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
