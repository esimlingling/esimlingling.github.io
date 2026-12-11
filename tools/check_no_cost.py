#!/usr/bin/env python3
"""Security guard: fails if any public repo file leaks supplier name, buy price, carrier names, or .xlsx files."""
from __future__ import annotations

import pathlib
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
FORBIDDEN_EXTENSIONS = {".xlsx", ".xls", ".docx", ".doc", ".csv"}
FORBIDDEN_TERMS = [
    "skysim",
    "gia_mua",
    "giá mua",
    "buy_price",
    "cost_price",
    "softbank",
    "kddi",
    "docomo",
    "billionconnect",
    "china unicom",
]
SKIP_DIRS = {".git", "private", "tools", "__pycache__"}
TEXT_EXTENSIONS = {".html", ".json", ".js", ".css", ".xml", ".txt", ".svg"}


def check_repo(root: pathlib.Path = REPO_ROOT) -> list[str]:
    errors: list[str] = []
    for path in root.rglob("*"):
        if any(part in SKIP_DIRS for part in path.relative_to(root).parts):
            continue
        if path.is_dir():
            continue
        if path.suffix.lower() in FORBIDDEN_EXTENSIONS:
            errors.append(f"Forbidden file in public repo: {path.relative_to(root)}")
            continue
        if path.suffix.lower() in TEXT_EXTENSIONS:
            text = path.read_text(encoding="utf-8", errors="ignore").lower()
            for term in FORBIDDEN_TERMS:
                if term in text:
                    errors.append(f"Forbidden term '{term}' found in {path.relative_to(root)}")
    return errors


def main() -> int:
    errors = check_repo()
    if errors:
        print("SECURITY CHECK FAILED:")
        for e in errors:
            print("  -", e)
        return 1
    print("SECURITY CHECK PASSED: No cost fields, supplier/carrier names, or .xlsx files in public output.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
