#!/usr/bin/env python3
"""Review new, approved MeetFlow recaps locally. Never calls a network service."""
import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile

HOME = Path.home()
CONFIG = HOME / ".config/meetflow"
ROOT = HOME / "Recordings/MeetFlow"
STATE = CONFIG / "recap-review.json"
TRIGGERS = {"manual", "mic-activity", "calendar"}


def digest(*parts):
    h = hashlib.sha256()
    for part in parts:
        h.update(len(part).to_bytes(8, "big"))
        h.update(part)
    return h.hexdigest()


def write(path, data):
    if path.is_symlink():
        raise ValueError("Unexpected link")
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        tmp = Path(stream.name)
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def save(state):
    write(STATE, json.dumps(state, sort_keys=True).encode())


def directories():
    if ROOT.is_symlink() or ROOT.parent.is_symlink():
        raise ValueError("Use the standard local recording folder")
    if ROOT.is_dir():
        for d in sorted(ROOT.iterdir()):
            if not d.name.startswith(".") and not d.is_symlink() and d.is_dir():
                yield d


def folder_id(path):
    return digest(os.fsencode(path.name))


def regular(path):
    return not path.is_symlink() and path.is_file() and path.stat().st_nlink == 1


def date(value):
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if parsed.tzinfo is None:
        raise ValueError("Missing time zone")
    return parsed


def eligible(state, path):
    """Check consent and completion before touching either text file."""
    config = CONFIG / "config.json"
    if not regular(config) or not regular(path / "meta.json"):
        return
    if json.loads(config.read_bytes()).get("summary", {}).get("enabled") is not True:
        return
    if any(os.path.lexists(path / flag) for flag in (".transcribing.json", "transcribe.requested")):
        return
    raw = (path / "meta.json").read_bytes()
    meta = json.loads(raw)
    if (meta.get("meetflow_summary_allowed") is not True or "import" in meta
            or meta.get("trigger") not in TRIGGERS or meta.get("stop_reason") == "import"
            or any(meta.get(k) for k in ("transcript_only", "summary_stale", "summary_status"))):
        return
    start, end = date(meta["started"]), date(meta["ended"])
    if start < date(state["since"]) or end <= start:
        return
    if not all(regular(path / name) for name in ("summary.md", "transcript.json")):
        return
    note = (path / "summary.md").read_bytes()
    speech = (path / "transcript.json").read_bytes()
    segments = json.loads(speech).get("segments")
    if not note.decode().strip() or not isinstance(segments, list) or not segments:
        return
    row = dict(id=folder_id(path), stamp=digest(raw, note, speech),
               started=meta["started"], ended=meta["ended"])
    return row, note, segments


def candidates(state, requested=None):
    seen = set(state["seen"])
    for path in directories():
        key = folder_id(path)
        if key in seen or (requested and key != requested):
            continue
        try:
            result = eligible(state, path)
        except (ValueError, TypeError, AttributeError, KeyError, FileNotFoundError):
            continue  # Ignore incomplete or malformed sessions.
        if result:
            yield path, *result


def check(state, args):
    for path, row, note, segments in candidates(state, args.id):
        if row["id"] == args.id and row["stamp"] == args.stamp:
            return path, note, segments
    raise ValueError("Recap changed, unavailable, already reviewed or outside consent")


def excerpt(segments, at):
    # Return small timestamped windows. Never expose raw audio or the whole library.
    lines = []
    for item in segments:
        if not isinstance(item, dict) or not isinstance(item.get("start_ms"), int):
            continue
        second = item["start_ms"] // 1000
        if at is None or abs(second - at) <= 45:
            lines.append([second, item.get("speaker"), str(item.get("text", ""))[:600]])
    if at is None and len(lines) > 30:
        return lines[:8] + lines[-22:]
    if at is not None and len(lines) > 60:
        closest = sorted(range(len(lines)), key=lambda i: abs(lines[i][0] - at))[:60]
        return [lines[i] for i in sorted(closest)]
    return lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init", help="Exclude existing folders once")
    commands.add_parser("pending", help="List only eligible new recordings")
    for command in ("read", "apply", "done"):
        child = commands.add_parser(command)
        child.add_argument("id")
        child.add_argument("stamp")
        if command == "read":
            child.add_argument("--at", type=int, help="Recorder offset in seconds")
    args = parser.parse_args()
    os.umask(0o077)
    if CONFIG.is_symlink() or CONFIG.parent.is_symlink() or STATE.is_symlink():
        raise ValueError("Use the standard local profile")
    CONFIG.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = os.open(CONFIG / ".recap-review.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX)
    if args.command == "init":
        if not STATE.exists():
            save(dict(since=datetime.now(timezone.utc).isoformat(),
                      seen=[folder_id(d) for d in directories()]))
        return
    if not regular(STATE):
        raise ValueError("Initialize review first")
    state = json.loads(STATE.read_bytes())
    if args.command == "pending":
        print(json.dumps([row for _, row, _, _ in candidates(state)]))
        return
    path, old, segments = check(state, args)
    if args.command == "read":
        data = dict(excerpts=excerpt(segments, args.at))
        if args.at is None:
            data["summary"] = old.decode()
        print(json.dumps(data, ensure_ascii=False))
        return
    if args.command == "apply":
        body = sys.stdin.buffer.read(131073)
        if len(body) > 131072 or b"\0" in body:
            raise ValueError("Invalid Markdown")
        heading, _, rest = body.decode().partition("\n")
        if not heading.startswith("# ") or not heading[2:].strip() or not rest.strip():
            raise ValueError("A title and a nonempty recap are required")
        check(state, args)
        if body != old:
            history = path / ".meetflow-history"
            if history.is_symlink():
                raise ValueError("Unexpected history link")
            history.mkdir(mode=0o700, exist_ok=True)
            with (history / ("before-review-" + args.stamp + ".md")).open("xb") as backup:
                backup.write(old)
                backup.flush()
                os.fsync(backup.fileno())
            check(state, args)
            write(path / "summary.md", body)
    state["seen"].append(args.id)
    save(state)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as exc:
        sys.exit(str(exc))
