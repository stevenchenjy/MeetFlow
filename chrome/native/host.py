"""Private per-recording Chrome Native Messaging relay. Installed by install.py."""
import base64
import fcntl
import json
import math
import os
from pathlib import Path
import re
import select
import signal
import stat
import struct
import sys
import time
import uuid


# Installer embeds one extension origin. The source copy refuses all requests.
ALLOWED_ORIGIN = None
MAX_REQUEST = 602_048
MAX_IMAGE = 450_000
LATEST = "latest.json"


class Rejected(Exception):
    pass


def receive():
    # One deadline covers both the frame header and body. Stop heartbeats and
    # clear the last slide even when a peer hangs midway through a message.
    deadline = time.monotonic() + 6

    def read(length):
        data = bytearray()
        while len(data) < length:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([0], [], [], remaining)[0]:
                raise Rejected("timeout")
            chunk = os.read(0, length - len(data))
            if not chunk:
                raise EOFError
            data.extend(chunk)
        return data

    size, = struct.unpack("<I", read(4))
    if not 1 <= size <= MAX_REQUEST:
        raise Rejected("invalid")
    value = json.loads(read(size).decode("utf-8"))
    if type(value) is not dict:
        raise Rejected("invalid")
    return value


def reply(**value):
    data = json.dumps(value, separators=(",", ":")).encode()
    sys.stdout.buffer.write(struct.pack("<I", len(data)) + data)
    sys.stdout.buffer.flush()


def private_file(info):
    return (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
            and info.st_nlink == 1 and stat.S_IMODE(info.st_mode) == 0o600)


def open_directory(*, exclusive=True):
    home = Path.home()
    fd = os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for component in (".config", "meetflow", "chrome-bridge"):
            child = os.open(component, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW,
                            dir_fd=fd)
            os.close(fd)
            fd = child
            info = os.fstat(fd)
            if info.st_uid != os.getuid() or info.st_mode & 0o022:
                raise Rejected("inactive")
        if stat.S_IMODE(info.st_mode) != 0o700:
            raise Rejected("inactive")
        if exclusive:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise Rejected("busy")
        return fd
    except BaseException:
        os.close(fd)
        raise


def valid_session(value):
    if type(value) is not str or len(value) != 36:
        return False
    try:
        return str(uuid.UUID(value)) == value.lower()
    except ValueError:
        return False


def lease(directory, room, session=None):
    fd = os.open("active.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, "rb") as source:
        info = os.fstat(fd)
        if not private_file(info) or info.st_size > 4096:
            raise Rejected("inactive")
        data = json.loads(source.read(4097).decode("utf-8"))
    if type(data) is not dict:
        raise Rejected("inactive")
    key = data.get("session")
    expiry = data.get("expires")
    pace = data.get("pace")
    if (type(data.get("version")) is not int or data["version"] != 1
            or data.get("room") != room
            or not valid_session(key)
            or (session is not None and key != session)
            or type(expiry) not in (float, int) or not math.isfinite(expiry)
            or not 0 < expiry - time.time() <= 12
            or pace not in ("regular", "reduced", "paused")):
        raise Rejected("inactive")
    return key, pace


def wait_for_lease(room, ignore):
    # Only the Mac can create a grant. An idle Meet tab never holds the
    # relay lock, creates a directory or clears another tab's packet.
    deadline = time.monotonic() + 20
    delay = 0
    while True:
        if select.select([0], [], [], delay)[0]:
            # No second message is legal until we acknowledge the grant.
            if not os.read(0, 1):
                raise EOFError
            raise Rejected("invalid")
        if time.monotonic() >= deadline:
            raise Rejected("inactive")
        try:
            directory = open_directory(exclusive=False)
            try:
                session, _ = lease(directory, room)
                if not ignore or session.lower() != ignore.lower():
                    return session
            finally:
                os.close(directory)
        except (FileNotFoundError, Rejected):
            # The directory appears on first use. A grant for another
            # room, or an expired one, does not authorize this tab.
            pass
        delay = 0.5


def check_latest(directory):
    try:
        info = os.stat(LATEST, dir_fd=directory, follow_symlinks=False)
    except FileNotFoundError:
        return False
    if not private_file(info):
        raise Rejected("inactive")
    return True


def clear(directory):
    if check_latest(directory):
        try:
            os.unlink(LATEST, dir_fd=directory)
        except FileNotFoundError:
            pass  # The app revoked the recording concurrently.


def publish(directory, payload):
    # Keep exactly one current frame. Never enqueue a slide history or log a room.
    name = ".pulse-" + uuid.uuid4().hex
    fd = os.open(name, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW,
                 0o600, dir_fd=directory)
    try:
        with os.fdopen(fd, "wb") as out:
            out.write(json.dumps(payload, separators=(",", ":")).encode())
        check_latest(directory)
        _, pace = lease(directory, payload["room"], payload["session"])
        if pace == "paused" and payload["presenting"]:
            clear(directory)
            return pace
        os.replace(name, LATEST, src_dir_fd=directory, dst_dir_fd=directory)
        return pace
    finally:
        try:
            os.unlink(name, dir_fd=directory)
        except FileNotFoundError:
            pass


def relay():
    if not ALLOWED_ORIGIN or len(sys.argv) < 2 or sys.argv[1] != ALLOWED_ORIGIN:
        raise Rejected("origin")
    start = receive()
    room = start.get("room")
    watching = start.get("op") == "watch"
    allowed = {"op", "room", "ignore"} if watching else {"op", "room"}
    if (start.keys() - allowed or start.get("op") not in ("start", "watch")
            or ("ignore" in start and not valid_session(start["ignore"]))
            or type(room) is not str
            or not re.fullmatch(r"[a-z]{3}-[a-z]{4}-[a-z]{3}", room)):
        raise Rejected("invalid")
    candidate = wait_for_lease(room, start.get("ignore")) if watching else None
    # Reopen and revalidate under the lock, including the session identity.
    # A rejected or stale request never owns the previous packet.
    directory = open_directory()
    authorized = False
    try:
        session, pace = lease(directory, room, candidate)
        authorized = True
        clear(directory)
        reply(ok=True, pace=pace, session=session)
        while True:
            message = receive()
            if message == {"op": "check", "room": room}:
                # Revalidate before sampling, without replacing the current
                # slide or extending the Mac's last known good heartbeat.
                _, pace = lease(directory, room, session)
                if pace == "paused":
                    clear(directory)
                reply(ok=True, pace=pace)
                continue
            if message == {"op": "stop"}:
                clear(directory)
                reply(ok=True, pace=pace)
                return
            if (message.get("op") != "pulse" or message.get("room") != room
                    or type(message.get("presenting")) is not bool
                    or message.keys() - {"op", "room", "presenting", "jpeg"}):
                raise Rejected("invalid")
            _, pace = lease(directory, room, session)
            payload = dict(version=1, session=session, room=room, at=time.time(),
                           presenting=message["presenting"] and pace != "paused")
            if "jpeg" in message:
                encoded = message["jpeg"]
                if (not message["presenting"] or type(encoded) is not str
                        or len(encoded) > MAX_IMAGE * 4 // 3):
                    raise Rejected("invalid")
                image = base64.b64decode(encoded, validate=True)
                if (len(image) > MAX_IMAGE or not image.startswith(b"\xff\xd8")
                        or not image.endswith(b"\xff\xd9")):
                    raise Rejected("invalid")
                if pace != "paused":
                    payload["jpeg"] = encoded
            pace = publish(directory, payload)
            reply(ok=True, pace=pace)
    finally:
        try:
            if authorized:
                clear(directory)
        finally:
            os.close(directory)


def disconnect(_signal, _frame):
    # Chrome can terminate a native host instead of closing its stdin first.
    # Unwind the same cleanup path used for an ordinary port disconnect.
    raise SystemExit(0)


if __name__ == "__main__":
    os.umask(0o077)
    signal.signal(signal.SIGTERM, disconnect)
    signal.signal(signal.SIGHUP, disconnect)
    try:
        relay()
    except EOFError:
        pass
    except (OSError, Rejected, ValueError, RecursionError, OverflowError) as exc:
        try:
            error = str(exc) if isinstance(exc, Rejected) else (
                "inactive" if isinstance(exc, OSError) else "invalid")
            reply(ok=False, error=error)
        except OSError:
            os._exit(1)
