#!/usr/bin/env python3
"""Import & clean supplier pricing spreadsheet (private/*.xlsx) -> private/cleaned_catalog.json + change report.
Implements Plan_Esim_Lingling Section 5.2 & Appendix A rules using Python 3.11+ standard library (zipfile + xml).
NEVER commits output from private/ to GitHub.
"""
from __future__ import annotations

import json
import math
import pathlib
import re
import sys
import xml.etree.ElementTree as ET
import zipfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
CONFIG_PATH = REPO_ROOT / "config.json"

# Regex safely matches GB/MB while excluding Mbps / MBps (Appendix A)
DATA_SIZE_RE = re.compile(r"(\d+(?:[.,]\d+)?)\s*(GB|MB)(?!ps)\b", re.IGNORECASE)
THROTTLE_MBPS_RE = re.compile(r"(?:throttled\s*|max\s*|up\s*to\s*)?(\d+)\s*mbps", re.IGNORECASE)
FIXED_DAYS_RE = re.compile(r"-\s*(\d+)\s*days?\s*-", re.IGNORECASE)

DEST_MAP = {
    "japan": ("nhat-ban", "Nhật Bản", "Nhật Bản"),
    "south korea": ("han-quoc", "Hàn Quốc", "Hàn Quốc"),
    "korea": ("han-quoc", "Hàn Quốc", "Hàn Quốc"),
    "thailand": ("thai-lan", "Thái Lan", "Thái Lan"),
    "china": ("trung-quoc", "Trung Quốc", "Trung Quốc đại lục"),
    "china + hong kong + macau": ("trung-quoc", "Trung Quốc", "Trung Quốc + Hồng Kông + Macao"),
    "singapore": ("singapore", "Singapore", "Singapore"),
    "singapore + malaysia": ("singapore", "Singapore", "Singapore + Malaysia"),
    "singapore + malaysia + thailand": ("singapore", "Singapore", "Singapore + Malaysia + Thái Lan"),
    "singapore + malaysia + indonesia": ("singapore", "Singapore", "Singapore + Malaysia + Indonesia"),
    "malaysia": ("malaysia", "Malaysia", "Malaysia"),
    "taiwan": ("dai-loan", "Đài Loan", "Đài Loan"),
    "usa": ("my", "Mỹ", "Mỹ"),
    "united states": ("my", "Mỹ", "Mỹ"),
    "usa + canada": ("my", "Mỹ", "Mỹ + Canada"),
    "usa + canada + mexico": ("my", "Mỹ", "Mỹ + Canada + Mexico"),
}


def calc_retail_price(buy_price: float, markup_rate: float, round_step: int) -> int:
    return int(math.ceil((buy_price * (1.0 + markup_rate)) / round_step) * round_step)


def read_xlsx_rows(xlsx_path: pathlib.Path) -> list[list[str]]:
    ns = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
    with zipfile.ZipFile(xlsx_path, "r") as zf:
        shared: list[str] = []
        if "xl/sharedStrings.xml" in zf.namelist():
            root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
            for si in root.findall("s:si", ns):
                shared.append("".join(t.text or "" for t in si.findall(".//s:t", ns)))
        sheet_xml = ET.fromstring(zf.read("xl/worksheets/sheet1.xml"))
        rows: list[list[str]] = []
        for row in sheet_xml.findall(".//s:sheetData/s:row", ns):
            vals: list[str] = []
            for cell in row.findall("s:c", ns):
                ctype = cell.attrib.get("t", "")
                if ctype == "inlineStr":
                    vals.append("".join(t.text or "" for t in cell.findall(".//s:t", ns)))
                else:
                    v = cell.find("s:v", ns)
                    raw = v.text if v is not None and v.text is not None else ""
                    if ctype == "s" and raw.isdigit():
                        vals.append(shared[int(raw)])
                    else:
                        vals.append(raw)
            if vals:
                rows.append(vals)
        return rows


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: python tools/import_skysim.py private/<supplier_file>.xlsx")
        return 1
    src = pathlib.Path(sys.argv[1])
    if not src.exists():
        print(f"File not found: {src}")
        return 1

    cfg = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    markup = float(cfg["markup_rate"])
    step = int(cfg["round_step"])

    rows = read_xlsx_rows(src)
    stats = {"read": 0, "hidden_24h": 0, "hidden_voice": 0, "hidden_over30": 0, "unmapped": 0, "kept": 0}
    dedup: dict[tuple, dict] = {}

    for row in rows[1:]:
        if len(row) < 3:
            continue
        name, days_raw, price_raw = row[0].strip(), row[1].strip(), row[2].strip()
        if not name or not price_raw:
            continue
        stats["read"] += 1
        lower = name.lower()

        if "voice" in lower or "(iij)" in lower and "natural day" in lower:
            stats["hidden_voice"] += 1
            continue
        if "/day" in lower and "natural day" not in lower:
            stats["hidden_24h"] += 1
            continue

        fixed_m = FIXED_DAYS_RE.search(name)
        try:
            days = int(fixed_m.group(1)) if fixed_m else int(float(days_raw))
            buy_price = float(price_raw)
        except ValueError:
            continue

        if days < 1 or days > 30:
            stats["hidden_over30"] += 1
            continue

        head = re.sub(r"^\[5g\]\s*|^co\s+", "", name.split("-")[0].strip(), flags=re.IGNORECASE)
        head = re.sub(r"\([^)]*\)", "", head).strip().lower()
        mapped = DEST_MAP.get(head)
        if not mapped:
            stats["unmapped"] += 1
            continue

        slug, dest_name, region_name = mapped
        if slug == "trung-quoc" and "tiktok" in lower:
            region_name = "Trung Quốc đại lục TikTok"

        size_m = DATA_SIZE_RE.search(name)
        mbps_m = THROTTLE_MBPS_RE.search(name)
        mbps = int(mbps_m.group(1)) if mbps_m else 0

        if mbps >= 5 or "unlimited" in lower:
            family = "Unlimited"
            if size_m and mbps >= 5:
                label = f"{size_m.group(1)}{size_m.group(2).upper()} tốc độ cao/ngày, sau đó {mbps}Mbps"
            elif mbps >= 5:
                label = f"Không giới hạn dung lượng, tốc độ tối đa {mbps}Mbps"
            else:
                label = "Không giới hạn"
        elif "natural day" in lower and size_m:
            family = "Theo ngày"
            label = f"{size_m.group(1)}{size_m.group(2).upper()}/ngày"
        elif size_m:
            family = "Data tổng"
            label = f"{size_m.group(1)}{size_m.group(2).upper()}"
        else:
            continue

        sell_price = calc_retail_price(buy_price, markup, step)
        key = (slug, region_name, family, label, days)
        if key not in dedup or sell_price < dedup[key]["sell_price"]:
            dedup[key] = {
                "slug": slug,
                "dest_name": dest_name,
                "region_name": region_name,
                "family": family,
                "label": label,
                "days": days,
                "buy_price": buy_price,
                "sell_price": sell_price,
            }

    stats["kept"] = len(dedup)
    out_dir = REPO_ROOT / "private"
    out_dir.mkdir(exist_ok=True)
    (out_dir / "cleaned_catalog.json").write_text(
        json.dumps({"stats": stats, "rows": list(dedup.values())}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print("IMPORT REPORT:", json.dumps(stats, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
