#!/usr/bin/env python3
"""Register or remove the per-user MeetFlow host in Google Chrome on macOS."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import stat
import sys
import tempfile

NAME = "local.meetflow.slides"
HERE = Path(__file__).resolve().parent
MARKER = "# MeetFlow Slides Native Messaging host"


def origin():
    manifest = json.loads((HERE.parent / "extension/manifest.json").read_text())
    public = base64.b64decode(manifest["key"], validate=True)
    if len(public) < 128:
        raise ValueError("Missing extension key")
    digits = hashlib.sha256(public).hexdigest()[:32]
    ident = "".join(chr(ord("a") + int(c, 16)) for c in digits)
    return "chrome-extension://" + ident + "/"


def check_target(path, create):
    # Resolve each child under HOME, rejecting links even on uninstallation.
    current = Path.home()
    for component in path.parent.relative_to(current).parts:
        current = current / component
        if current.is_symlink():
            raise ValueError("Refusing an unexpected directory link")
        if create:
            current.mkdir(mode=0o700, exist_ok=True)
        if current.exists():
            st = current.stat()
            if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022:
                raise ValueError("Unsafe destination directory")
    if path.is_symlink():
        raise ValueError("Refusing a linked destination")
    if path.exists():
        st = path.stat()
        if (not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid()
                or st.st_nlink != 1 or st.st_size > 100_000):
            raise ValueError("Refusing an unexpected file")


def atomic(path, text, mode):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        tmp = Path(stream.name)
        try:
            os.fchmod(stream.fileno(), mode)
            stream.write(text.encode())
            stream.flush()
            os.fsync(stream.fileno())
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--uninstall", action="store_true")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("This installer supports macOS only.")
    os.umask(0o077)
    host = Path.home() / ".config/meetflow" / (NAME + ".py")
    registration = (Path.home() / "Library/Application Support/Google/Chrome/"
                    "NativeMessagingHosts" / (NAME + ".json"))
    for path in (host, registration):
        check_target(path, not args.uninstall)
    if host.exists() and MARKER not in host.read_text().splitlines()[:2]:
        raise ValueError("An unrelated executable already exists at the destination")
    if registration.exists():
        previous = json.loads(registration.read_text())
        if previous.get("name") != NAME or previous.get("path") != str(host):
            raise ValueError("An unrelated native host is already registered")
    if args.uninstall:
        registration.unlink(missing_ok=True)
        host.unlink(missing_ok=True)
        print("MeetFlow Slides host removed. No recording files were changed.")
        return

    allowed = origin()
    executable = str(Path(sys.executable).resolve(strict=True))
    if any(c.isspace() for c in executable) or len(executable.encode()) > 120:
        raise ValueError("Use a Python interpreter with a short path without spaces")
    template = (HERE / "host.py").read_text()
    if template.count("ALLOWED_ORIGIN = None") != 1:
        raise ValueError("Unexpected native host template")
    code = template.replace("ALLOWED_ORIGIN = None", f"ALLOWED_ORIGIN = {allowed!r}")
    program = f"#!{executable} -I\n{MARKER}\n{code}"
    compile(program, str(host), "exec")
    atomic(host, program, 0o700)
    document = dict(name=NAME, description="MeetFlow Slides local connection",
                    path=str(host), type="stdio", allowed_origins=[allowed])
    atomic(registration, json.dumps(document, indent=2) + "\n", 0o600)
    print(f"Registered {NAME} for {allowed}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
