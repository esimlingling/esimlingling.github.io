#!/usr/bin/env python3
"""Export public retail-only data/*.json from private/cleaned_catalog.json.
Strictly strips buy_price and any supplier/carrier metadata, then outputs a price change diff report.
"""
from __future__ import annotations

import json
import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
PRIVATE_CATALOG = REPO_ROOT / "private" / "cleaned_catalog.json"
DATA_DIR = REPO_ROOT / "data"


def slugify(text: str) -> str:
    s = text.lower().strip()
    repl = {"đ": "d", "á": "a", "à": "a", "ả": "a", "ã": "a", "ạ": "a", "ă": "a", "â": "a",
            "é": "e", "è": "e", "ẻ": "e", "ẽ": "e", "ẹ": "e", "ê": "e", "í": "i", "ì": "i",
            "ó": "o", "ò": "o", "ô": "o", "ơ": "o", "ú": "u", "ù": "u", "ư": "u", "ý": "y"}
    for k, v in repl.items():
        s = s.replace(k, v)
    return re.sub(r"[^a-z0-9]+", "-", s).strip("-")


def main() -> int:
    if not PRIVATE_CATALOG.exists():
        print(f"Missing {PRIVATE_CATALOG}. Run tools/import_skysim.py first.")
        return 1

    catalog = json.loads(PRIVATE_CATALOG.read_text(encoding="utf-8"))
    by_slug: dict[str, dict] = {}
    for row in catalog["rows"]:
        slug = row["slug"]
        dest = by_slug.setdefault(slug, {"slug": slug, "name": row["dest_name"], "regions": {}})
        reg_name = row["region_name"]
        reg_id = slugify(reg_name)
        reg = dest["regions"].setdefault(reg_id, {"id": reg_id, "name": reg_name, "plans": {}})
        plan_key = (row["family"], row["label"])
        plan_id = f"{reg_id}--{slugify(row['family'])}--{slugify(row['label'])}"
        plan = reg["plans"].setdefault(plan_key, {
            "id": plan_id,
            "family": row["family"],
            "label": row["label"],
            "note": "Dùng được cả TikTok" if "TikTok" in reg_name else "",
            "days": [],
            "prices": {},
        })
        d = int(row["days"])
        plan["prices"][str(d)] = int(row["sell_price"])
        if d not in plan["days"]:
            plan["days"].append(d)

    large_changes: list[str] = []
    for slug, dest in by_slug.items():
        out_path = DATA_DIR / f"{slug}.json"
        old_prices: dict[tuple[str, str], int] = {}
        if out_path.exists():
            old_data = json.loads(out_path.read_text(encoding="utf-8"))
            for r in old_data.get("regions", []):
                for p in r.get("plans", []):
                    for dk, pv in p.get("prices", {}).items():
                        old_prices[(p["id"], dk)] = int(pv)

        regions_list = []
        for reg in dest["regions"].values():
            plans_list = []
            for plan in reg["plans"].values():
                plan["days"].sort()
                for dk, pv in plan["prices"].items():
                    old_v = old_prices.get((plan["id"], dk))
                    if old_v and abs(pv - old_v) / old_v > 0.20:
                        large_changes.append(f"{slug} {plan['label']} {dk}d: {old_v} -> {pv}")
                plans_list.append(plan)
            regions_list.append({"id": reg["id"], "name": reg["name"], "plans": plans_list})

        payload = {"slug": slug, "name": dest["name"], "regions": regions_list}
        out_path.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    print(f"Exported {len(by_slug)} destination JSON files to data/.")
    if large_changes:
        print("PRICE CHANGE WARNING (>20%):")
        for line in large_changes[:30]:
            print("  -", line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
