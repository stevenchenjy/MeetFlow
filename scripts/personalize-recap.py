#!/usr/bin/env python3
"""Apply the personal editorial brief without changing recording or sharing choices."""
import argparse
import json
import os
from pathlib import Path
import tempfile


def apply_template(path, brief):
    if path.is_symlink():
        raise ValueError("Please use a regular configuration file.")
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    original = path.read_bytes() if path.exists() else None
    data = json.loads(original) if original is not None else {}
    summary = data.setdefault("summary", {})
    if summary.get("template") == brief:
        return False
    if summary.get("template"):
        raise ValueError("A custom template already exists. It has been left unchanged.")
    summary["template"] = brief
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, mode="w", encoding="utf-8") as out:
        tmp = Path(out.name)
        json.dump(data, out, ensure_ascii=False, indent=2)
        out.write("\n")
        out.flush()
        os.fsync(out.fileno())
    try:
        if (path.read_bytes() if path.exists() else None) != original:
            raise RuntimeError("Settings changed during update. No changes applied.")
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)
    return True


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=Path.home()/".config/meetflow/config.json")
    args = parser.parse_args()
    template = (Path(__file__).resolve().parents[1]/"Resources/MeetFlowRecap.md").read_text().strip()
    print("Applied detailed minutes." if apply_template(args.config, template) else "Already configured.")
