"""Run the recap reviewer against temporary, isolated MeetFlow libraries."""
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().with_name("recap-review.py")
OLD = "# Planning\n\nDraft reviewed.\n"
NEW = "# Planning review\n\nThe team approved the draft.\n"


class RecapReviewTests(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.home = Path(home.name).resolve()
        self.root = self.home / "Recordings/MeetFlow"
        self.root.mkdir(parents=True)
        self.config = self.home / ".config/meetflow/config.json"
        self.config.parent.mkdir(parents=True)
        self.set_enabled(True)
        self.session("Existing")
        self.cli("init")

    def set_enabled(self, enabled):
        self.config.write_text(json.dumps({"summary": {"enabled": enabled}}))

    def cli(self, *args, body="", success=True):
        p = subprocess.run(
            [sys.executable, "-B", SCRIPT, *args], cwd=self.home,
            env={"HOME": str(self.home), "PATH": os.defpath},
            input=body, encoding="utf-8", capture_output=True, timeout=10,
        )
        self.assertEqual(p.returncode == 0, success, p.stderr or p.stdout)
        return p.stdout

    def session(self, label="Planning", **overrides):
        start = datetime.now(timezone.utc) + timedelta(seconds=5)
        end = start + timedelta(minutes=10)
        path = self.root / (start.strftime("%Y.%m.%d-%H%M ") + label)
        path.mkdir()
        meta = {
            "started": start.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "ended": end.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "trigger": "manual", "meetflow_summary_allowed": True, **overrides,
        }
        (path / "meta.json").write_text(json.dumps(meta))
        (path / "transcript.json").write_text(json.dumps({
            "engine": "whisper", "model": "test", "created_at": meta["ended"],
            "segments": [{"speaker": "them", "start_ms": 100, "end_ms": 900,
                          "text": "Approved."}],
        }))
        (path / "summary.md").write_text(OLD)
        return path

    def pending(self):
        return json.loads(self.cli("pending"))

    def claim(self):
        row, = self.pending()
        return row["id"], row["stamp"]

    def test_only_approved_complete_recordings_after_init(self):
        self.assertEqual(self.pending(), [])
        for i, fields in enumerate([
            {"meetflow_summary_allowed": False}, {"meetflow_summary_allowed": "true"},
            {"trigger": "import"}, {"transcript_only": True}, {"summary_stale": True},
            {"stop_reason": "import"}, {"import": {}}, {"ended": None},
        ]):
            self.session(str(i), **fields)
        missing = self.session("Missing approval") / "meta.json"
        data = json.loads(missing.read_text())
        del data["meetflow_summary_allowed"]
        missing.write_text(json.dumps(data))
        (self.session("Incomplete") / "transcript.json").unlink()
        (self.session("No recap") / "summary.md").unlink()
        for flag in (".transcribing.json", "transcribe.requested"):
            (self.session(flag) / flag).touch()
        self.assertEqual(self.pending(), [])
        self.session()
        claim = self.claim()
        self.assertEqual(self.claim(), claim)
        self.cli("done", *claim)
        self.assertEqual(self.pending(), [])

    def test_links_and_hidden_directories_are_skipped(self):
        hidden = self.root / ".hidden"
        self.session("Hidden").rename(hidden)
        (self.root / "Alias").symlink_to(hidden, target_is_directory=True)
        for name in ("meta.json", "summary.md", "transcript.json"):
            file = self.session(name) / name
            file.unlink()
            file.symlink_to(hidden / name)
        self.assertEqual(self.pending(), [])

    def test_recheck_consent_before_apply(self):
        path = self.session()
        claim = self.claim()
        self.set_enabled(False)
        self.assertEqual(self.pending(), [])
        self.cli("apply", *claim, body=NEW, success=False)
        self.set_enabled(True)
        meta = path / "meta.json"
        data = json.loads(meta.read_text())
        data["meetflow_summary_allowed"] = False
        meta.write_text(json.dumps(data))
        self.cli("apply", *claim, body=NEW, success=False)
        self.assertEqual((path / "summary.md").read_text(), OLD)

    def test_changed_recap_and_transcript_invalidate_the_stamp(self):
        path = self.session()
        for name in ("summary.md", "transcript.json"):
            claim = self.claim()
            with (path / name).open("a") as file:
                file.write("\n")
            self.cli("apply", *claim, body=NEW, success=False)
            self.cli("done", *claim, success=False)
            self.assertNotEqual(self.claim(), claim)
        self.assertEqual((path / "summary.md").read_text(), OLD + "\n")

    def test_excerpts_and_consent_on_read(self):
        path = self.session(trigger="mic-activity")
        words = [{"speaker": "me", "start_ms": i*1000, "text": str(i)} for i in range(180)]
        (path / "transcript.json").write_text(json.dumps({"segments": words}))
        claim = self.claim()
        self.cli("init")  # Must not silently reset the baseline.
        data = json.loads(self.cli("read", *claim))
        self.assertEqual(data["summary"], OLD)
        self.assertEqual(len(data["excerpts"]), 30)
        self.assertEqual(data["excerpts"][-1][0], 179)
        window = json.loads(self.cli("read", *claim, "--at", "80"))
        self.assertIn([80, "me", "80"], window["excerpts"])
        self.assertNotIn("summary", window)
        self.set_enabled(False)
        self.cli("read", *claim, success=False)

    def test_history_link_cannot_redirect_backups(self):
        path = self.session(trigger="calendar")
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        (path / ".meetflow-history").symlink_to(elsewhere, target_is_directory=True)
        self.cli("apply", *self.claim(), body=NEW, success=False)
        self.assertEqual((path / "summary.md").read_text(), OLD)
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_validated_update_has_private_backup_and_runs_once(self):
        path = self.session()
        intact = {file: file.read_bytes() for file in path.iterdir() if file.suffix == ".json"}
        claim = self.claim()
        self.cli("apply", *claim, body="Missing heading\n", success=False)
        summary = path / "summary.md"
        self.assertEqual(summary.read_text(), OLD)
        self.assertEqual(self.claim(), claim)
        self.cli("apply", *claim, body=NEW)
        self.assertEqual(summary.read_text(), NEW)
        backup, = (path / ".meetflow-history").glob("*.md")
        self.assertEqual(backup.read_text(), OLD)
        for file in (backup, summary):
            self.assertEqual(file.stat().st_mode & 0o077, 0)
        for file, contents in intact.items():
            self.assertEqual(file.read_bytes(), contents)
        self.assertEqual(self.pending(), [])


if __name__ == "__main__":
    unittest.main()
