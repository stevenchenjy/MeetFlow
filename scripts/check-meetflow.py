#!/usr/bin/env python3
"""Exercise the actual Mac bundle with a synthetic meeting in a fresh data home."""
import argparse
import array
import json
import os
from pathlib import Path
import subprocess
import tempfile
import wave

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path, help="Local path to MeetFlow.app")
parser.add_argument("--with-codex", action="store_true",
                    help="Send this fictional transcript to Codex through the existing ChatGPT login")
parser.add_argument("--two-tracks", action="store_true",
                    help="Also test two generated local tracks, speaker labels and the stereo archive")
parser.add_argument("--keep", type=Path, help="Create this new directory and retain the test run")
args = parser.parse_args()
app = args.app.resolve()
exe = app / "Contents/MacOS/MeetFlow"
story = ("This is a fictional product review. We initially proposed a full release this Friday. "
         "The load test failed, so our final decision is to release to only ten percent of customers. "
         "Alex will send the revised load test report by Thursday afternoon. "
         "We have not set a date for the full release. We will revisit that decision next week.")


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def verify(home):
    env = dict(os.environ, MEETFLOW_DATA_HOME=str(home))
    env["CODEX_HOME"] = os.environ.get("CODEX_HOME") or str(Path.home() / ".codex")

    def invoke(*cmd):
        return subprocess.check_output([exe, *cmd], cwd=home, env=env, text=True)

    # A synced Documents folder can automatically annotate the top-level
    # directory with FinderInfo after the strict build-time verification.
    subprocess.run(["codesign", "--verify", "--deep", app], check=True)
    workflow = json.loads(invoke("workflow"))
    print(json.dumps(workflow, indent=2), flush=True)
    require(workflow["ask_to_record"] is True, "First run should ask before recording")
    require(not workflow["auto_record"] and not workflow["summary_enabled"], "First run must be opt-in")
    require(workflow["auto_scenes"] is False, "Automatic scenes must be opt-in")
    require(workflow["audio"] == "app" and workflow["language"] == "English", "Unexpected workflow")
    require(workflow["model_present"], "This test expects the bundled Whisper model")
    require(Path(workflow["root"]).resolve() == home / "Recordings/MeetFlow", "Wrong recordings root")
    audio = home / "English product review.aiff"
    subprocess.run(["say", "-v", "Samantha", "-r", "162", "-o", audio, story], check=True)
    flags = []
    if args.with_codex:
        config = home / ".config/meetflow/config.json"
        config.parent.mkdir(parents=True, exist_ok=True)
        config.write_text(json.dumps({"summary": {"enabled": True}}))
        flags.append("--summary")
    invoke("transcribe", "--save-to-recordings", *flags, audio)
    sessions = list(Path(workflow["root"]).glob("*/transcript.json"))
    require(len(sessions) == 1, "Expected one new transcript")
    session = sessions[0].parent
    data = json.loads(sessions[0].read_text())
    require(data["engine"] == "whisper", "Unexpected transcription engine")
    transcript = (session / "transcript.md").read_text()
    require("Alex" in transcript and "Thursday" in transcript, "Missing owner or deadline")
    require(all(p.stat().st_mode & 0o077 == 0 for p in (session, sessions[0], session / "transcript.md")),
            "Check recording file permissions")
    print(transcript)
    notes = session / "summary.md"
    require(notes.exists() == args.with_codex, "Unexpected notes state. Check login, availability and quota.")
    if args.with_codex:
        result = notes.read_text()
        print(result)
        require(all(s in result for s in ("Alex", "Thursday", "10%", "[00:00:")), "Verify the sample notes")
    print("Verified synthetic import and", len(data["segments"]), "segments.")
    if args.two_tracks:
        verify_tracks(home, invoke)


def verify_tracks(home, invoke):
    call = home / "Recordings/MeetFlow/2026.12.22-1200 Demo call"
    call.mkdir(mode=0o700)
    tracks = [
        ("mic", "Samantha", "Welcome to the quarterly budget review. "
                            "The travel budget is now five thousand dollars. [[slnc 10000]]"),
        ("system", "Daniel", "[[slnc 7000]] Thank you. I will send the updated budget to Maria by Friday morning."),
    ]
    for name, voice, words in tracks:
        subprocess.run(["say", "-v", voice, "-r", "156", "-o", call / (name + ".caf"), words], check=True)
    (call / "meta.json").write_text(json.dumps({
        "title": "Demo call", "duration_seconds": 15, "trigger": "manual", "stop_reason": "manual",
        "started": "2026-12-22T12:00:00Z", "ended": "2026-12-22T12:00:15Z",
        "files": {"mic": "mic.caf", "system": "system.caf"},
        "start_offset_ms": {"mic": 0, "system": 0}, "meetflow_summary_allowed": False,
    }))
    invoke("process", call)
    require(not (call / "summary.md").exists(), "Offline session unexpectedly produced notes")
    segments = json.loads((call / "transcript.json").read_text())["segments"]
    require(any(s["speaker"] == "me" and "travel" in s["text"].lower() for s in segments), "Mic not recognized")
    require(any(s["speaker"] == "them" and "Friday" in s["text"] for s in segments), "Remote not recognized")
    wav = home / "channels.wav"
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", call / "audio.m4a", wav], check=True)
    with wave.open(str(wav)) as source:
        require(source.getnchannels() == 2, "Expected stereo")
        for channel, start in enumerate((0, 7)):
            source.setpos(start * source.getframerate())
            samples = array.array("h", source.readframes(4 * source.getframerate()))
            energy = [sum(x*x for x in samples[i::2]) for i in range(2)]
            require(energy[channel] > 100 * energy[1-channel], "Audio channels mixed or reversed")
    print("Verified local and remote speaker labels, independent stereo channels and offline-only consent.")


if args.keep:
    target = args.keep.resolve()
    target.mkdir(mode=0o700, parents=True, exist_ok=False)
    verify(target)
else:
    with tempfile.TemporaryDirectory(prefix="meetflow-test-") as directory:
        verify(Path(directory).resolve())
