"""Summarize paired synthetic outputs without treating style as exact-match data."""
import json
import sys
from pathlib import Path


def summarize(name):
    with (Path("build") / f"{name}.jsonl").open() as f:
        header, *rows, summary = map(json.loads, f)
    assert header["extended"] and len(rows) == (74 if header["variant"] == "lt" else 84)
    print(name, "short median (s):", round(summary["warm_s"]["short"]["median"], 2))
    if "load_s" in header:
        print("cold (s):", round(header["load_s"] + rows[0]["seconds"], 2),
              "peak MLX (GB):", round(max(r["peak_gb"] for r in rows), 2),
              "invalid or incomplete:", [r["id"] for r in rows if r["status"] in {"invalid-json", "incomplete"}])
    for locale in ["en-US", "pt-BR"]:
        data = [r for r in rows if r["locale"] == locale]
        fixes = [r for r in data if r["task"] in {"fix", "protected", "paragraph"}]
        controls = [r for r in data if r["task"] == "keep"]
        assert len(fixes) == 28 and len(controls) == 9
        print(locale, "exact /28:", sum(r["status"] == "exact" for r in fixes),
              "held-out /8:", sum(r["id"] > 60 and r["status"] == "exact" for r in fixes),
              "unchanged /9:", sum(r["status"] == "exact" for r in controls),
              "protected changes:", [r["id"] for r in data if r["status"] == "protected-change"],
              "new rule flags:", [r["id"] for r in data if r.get("new_rules")])


if sys.argv[1:]:
    for name in sys.argv[1:]:
        summarize(name)
else:
    summarize("lt")
    for engine in ["structured", "apple"]:
        for mode in ["plain", "lt", "pt"]:
            summarize(f"{engine}-{mode}")
