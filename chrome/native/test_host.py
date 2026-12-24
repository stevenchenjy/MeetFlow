"""Exercise the actual executable and Chrome framing, only in a disposable HOME."""
import base64
import json
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

HERE = Path(__file__).resolve().parent
ROOM = "abc-defg-hij"
START = dict(op="start", room=ROOM)
WATCH = dict(op="watch", room=ROOM)
PULSE = dict(op="pulse", room=ROOM, presenting=False)
# Only the JPEG envelope is checked here. Decoding belongs to the Mac app.
JPEG = base64.b64encode(b"\xff\xd8sample\xff\xd9").decode()
SLIDE = dict(PULSE, presenting=True, jpeg=JPEG)
OK = dict(ok=True, pace="regular")


def pack(message):
    body = json.dumps(message).encode()
    return struct.pack("<I", len(body)) + body


def read(proc):
    if not select.select([proc.stdout], [], [], 5)[0]:
        raise AssertionError("No host response")
    size, = struct.unpack("<I", proc.stdout.read(4))
    return json.loads(proc.stdout.read(size))


def request(proc, message):
    proc.stdin.write(pack(message))
    proc.stdin.flush()
    return read(proc)


@unittest.skipUnless(sys.platform == "darwin", "Mac-only host")
class RelayTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.env = {"HOME": str(self.home), "PATH": os.defpath}
        self.install()
        self.manifest = self.home / ("Library/Application Support/Google/Chrome/"
                                     "NativeMessagingHosts/local.meetflow.slides.json")
        data = json.loads(self.manifest.read_text())
        self.origin, = data["allowed_origins"]
        self.assertRegex(self.origin, "^chrome-extension://[a-p]{32}/$")
        self.host = Path(data["path"])
        self.assertIn(self.home, self.host.parents)
        self.root = self.home / ".config/meetflow/chrome-bridge"
        self.root.mkdir(mode=0o700)
        self.active = self.root / "active.json"
        self.latest = self.root / "latest.json"
        self.session = str(uuid.uuid4()).upper()
        self.authorize()

    def install(self, *flags, success=True):
        result = subprocess.run([sys.executable, "-I", HERE / "install.py", *flags],
                                env=self.env, capture_output=True, timeout=10)
        self.assertEqual(result.returncode == 0, success, result.stderr)

    def authorize(self, **values):
        data = dict(version=1, room=ROOM, session=self.session, pace="regular",
                    expires=time.time() + 8)
        data.update(values)
        self.active.write_text(json.dumps(data))
        self.active.chmod(0o600)

    def spawn(self, origin=None):
        proc = subprocess.Popen([self.host, self.origin if origin is None else origin],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, env=self.env)

        def cleanup():
            if not proc.stdin.closed:
                proc.stdin.close()
            if proc.poll() is None:
                proc.wait(timeout=5)
            errors = proc.stderr.read()
            proc.stdout.close()
            proc.stderr.close()
            self.assertEqual(errors, b"")

        self.addCleanup(cleanup)
        return proc

    def connected(self):
        proc = self.spawn()
        self.assertEqual(request(proc, START), dict(OK, session=self.session))
        return proc

    def watching(self, **values):
        proc = self.spawn()
        proc.stdin.write(pack(dict(WATCH, **values)))
        proc.stdin.flush()
        self.assertFalse(select.select([proc.stdout], [], [], 0.65)[0])
        return proc

    def test_watch_waits_for_first_approved_recording_and_binds_to_it(self):
        self.active.unlink()
        self.root.rmdir()
        proc = self.watching()
        self.assertFalse(self.root.exists())
        self.root.mkdir(mode=0o700)
        self.authorize(pace="reduced")
        self.assertEqual(read(proc), dict(ok=True, session=self.session, pace="reduced"))
        self.assertFalse(self.latest.exists())
        self.assertEqual(request(proc, SLIDE), dict(ok=True, pace="reduced"))
        self.assertEqual(json.loads(self.latest.read_text())["session"], self.session)
        self.authorize(session=str(uuid.uuid4()))
        self.assertEqual(request(proc, PULSE), dict(ok=False, error="inactive"))
        proc.wait(timeout=5)
        self.assertFalse(self.latest.exists())

    def test_foreign_watch_never_blocks_manual_connection_or_removes_its_frame(self):
        self.latest.write_bytes(b"previous packet")
        self.latest.chmod(0o600)
        watcher = self.watching(room="def-ghij-klm")
        self.assertEqual(self.latest.read_bytes(), b"previous packet")
        owner = self.connected()
        self.assertEqual(request(owner, SLIDE), OK)
        packet = self.latest.read_bytes()
        self.assertEqual(request(self.spawn(), WATCH), dict(ok=False, error="busy"))
        watcher.stdin.close()
        self.assertEqual(watcher.wait(timeout=2), 0)
        self.assertEqual(watcher.stdout.read(), b"")
        self.assertEqual(packet, self.latest.read_bytes())

    def test_watch_skips_ignored_session_until_next_grant(self):
        proc = self.watching(ignore=self.session.lower())
        self.assertFalse(self.latest.exists())
        self.session = str(uuid.uuid4())
        self.authorize()
        self.assertEqual(read(proc), dict(OK, session=self.session))
        self.assertEqual(request(proc, PULSE), OK)
        self.assertEqual(request(proc, {"op": "stop"}), OK)
        proc.wait(timeout=5)
        self.assertFalse(self.latest.exists())

    def test_watch_rejects_invalid_envelopes_and_premature_pulses(self):
        for message in (dict(WATCH, ignore=None), dict(WATCH, ignore="bad-id"),
                        dict(WATCH, room="bad"), dict(WATCH, session=self.session),
                        dict(WATCH, presenting=True), dict(START, ignore=self.session)):
            self.assertEqual(request(self.spawn(), message), dict(ok=False, error="invalid"))
        self.active.unlink()
        proc = self.watching()
        self.assertEqual(request(proc, SLIDE), dict(ok=False, error="invalid"))
        proc.wait(timeout=2)
        self.assertFalse(self.latest.exists())

    def test_installer_and_origin(self):
        self.assertEqual(self.host.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.manifest.stat().st_mode & 0o777, 0o600)
        self.assertEqual(read(self.spawn(self.origin + "other")), dict(ok=False, error="origin"))
        self.install()
        self.install("--uninstall")
        self.install("--uninstall")
        self.assertFalse(self.host.exists())
        self.assertFalse(self.manifest.exists())
        self.assertTrue(self.active.exists())

    def test_check_validates_without_publishing_or_refreshing(self):
        proc = self.connected()
        check = {"op": "check", "room": ROOM}
        self.assertEqual(request(proc, check), OK)
        self.assertFalse(self.latest.exists())
        self.assertEqual(request(proc, SLIDE), OK)
        previous = self.latest.read_bytes()
        self.authorize(pace="reduced")
        self.assertEqual(request(proc, check), dict(ok=True, pace="reduced"))
        self.assertEqual(previous, self.latest.read_bytes())
        self.authorize(pace="paused")
        self.assertEqual(request(proc, check), dict(ok=True, pace="paused"))
        self.assertFalse(self.latest.exists())
        self.authorize(session=str(uuid.uuid4()))
        self.assertFalse(request(proc, check)["ok"])

    def test_start_pulse_stop(self):
        proc = self.connected()
        self.assertFalse(self.latest.exists())
        self.assertEqual(request(proc, SLIDE), OK)
        data = json.loads(self.latest.read_text())
        self.assertLess(abs(data.pop("at") - time.time()), 2)
        self.assertEqual(data, dict(version=1, session=self.session, room=ROOM,
                                    presenting=True, jpeg=JPEG))
        self.assertEqual(self.latest.stat().st_mode & 0o777, 0o600)
        self.assertEqual(request(proc, PULSE), OK)
        self.assertNotIn("jpeg", json.loads(self.latest.read_text()))
        self.assertEqual(request(proc, {"op": "stop"}), OK)
        self.assertEqual(proc.wait(timeout=5), 0)
        self.assertEqual(list(self.root.iterdir()), [self.active])

    def test_second_process_cannot_overwrite_or_remove_current_frame(self):
        owner = self.connected()
        self.assertEqual(request(owner, SLIDE), OK)
        other = self.spawn()
        self.assertEqual(request(other, START), dict(ok=False, error="busy"))
        other.wait(timeout=5)
        self.assertTrue(self.latest.exists())
        owner.stdin.close()
        owner.wait(timeout=5)
        self.assertFalse(self.latest.exists())

    def test_interrupted_or_stalled_peer_clears_the_last_slide(self):
        for abrupt in (True, False):
            self.authorize()
            proc = self.connected()
            self.assertEqual(request(proc, SLIDE), OK)
            if abrupt:
                proc.terminate()
            else:
                proc.stdin.write(pack(PULSE)[:2])
                proc.stdin.flush()
            proc.wait(timeout=10)
            if not abrupt:
                self.assertEqual(read(proc), dict(ok=False, error="timeout"))
            self.assertFalse(self.latest.exists())

    def test_missing_expired_or_foreign_consent(self):
        self.active.unlink()
        self.assertFalse(request(self.spawn(), START)["ok"])
        for fields in (dict(expires=time.time()-1), dict(expires=time.time()+3600),
                       dict(expires=float("nan")), dict(version=True),
                       dict(room="xyz-xyzx-xyz"), dict(session="invalid")):
            self.authorize(**fields)
            self.assertFalse(request(self.spawn(), START)["ok"])
            self.assertFalse(self.latest.exists())

    def test_renewal_and_thermal_suspension(self):
        proc = self.connected()
        self.authorize(pace="reduced")
        self.assertEqual(request(proc, SLIDE), dict(ok=True, pace="reduced"))
        self.assertIn("jpeg", json.loads(self.latest.read_text()))
        self.authorize(pace="paused")
        self.assertEqual(request(proc, SLIDE), dict(ok=True, pace="paused"))
        data = json.loads(self.latest.read_text())
        self.assertFalse(data["presenting"])
        self.assertNotIn("jpeg", data)

    def test_lease_changes_invalidate_stream(self):
        for mode in ("revoked", "switched", "new-session"):
            self.authorize()
            proc = self.connected()
            self.assertEqual(request(proc, SLIDE), OK)
            if mode == "revoked":
                self.active.unlink()
            elif mode == "switched":
                self.authorize(room="xyz-xyzx-xyz")
            else:
                self.authorize(session=str(uuid.uuid4()))
            self.assertFalse(request(proc, SLIDE)["ok"])
            proc.wait(timeout=5)
            self.assertFalse(self.latest.exists())

    def test_links_and_permissions(self):
        self.active.chmod(0o644)
        self.assertFalse(request(self.spawn(), START)["ok"])
        self.authorize()
        target = self.home / "other"
        self.active.rename(target)
        self.active.symlink_to(target)
        self.assertFalse(request(self.spawn(), START)["ok"])
        self.active.unlink()
        self.authorize()
        self.latest.symlink_to(target)
        original = target.read_bytes()
        self.assertFalse(request(self.spawn(), START)["ok"])
        self.assertEqual(target.read_bytes(), original)
        self.assertTrue(self.latest.is_symlink())
        self.manifest.unlink()
        self.manifest.symlink_to(target)
        self.install(success=False)
        self.install("--uninstall", success=False)
        self.assertEqual(target.read_bytes(), original)

    def test_untrusted_payloads(self):
        for message in (dict(SLIDE, room="def-ghij-klm"), dict(PULSE, jpeg=JPEG),
                        dict(SLIDE, jpeg="garbage"), dict(SLIDE, jpeg="ZGF0YQ=="),
                        dict(PULSE, presenting=1), dict(SLIDE, jpeg="x"*600001), START):
            self.authorize()
            proc = self.connected()
            self.assertFalse(request(proc, message)["ok"])
            proc.wait(timeout=5)
            self.assertFalse(self.latest.exists())

    def test_length_limit_and_midframe_eof(self):
        proc = self.connected()
        proc.stdin.write(struct.pack("<I", 100_000_000))
        proc.stdin.flush()
        self.assertFalse(read(proc)["ok"])
        proc.wait(timeout=5)
        proc = self.connected()
        self.assertEqual(request(proc, SLIDE), OK)
        proc.stdin.write(pack(SLIDE)[:-2])
        proc.stdin.close()
        proc.wait(timeout=5)
        self.assertFalse(self.latest.exists())


if __name__ == "__main__":
    unittest.main()
