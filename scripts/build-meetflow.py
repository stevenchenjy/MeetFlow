#!/usr/bin/env python3
"""Build a self-contained, locally signed MeetFlow.app on macOS."""
import argparse
import hashlib
import pathlib
import plistlib
import shutil
import subprocess
import tempfile

Path = pathlib.Path
repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--model", type=Path, help="Bundle the pinned whisper.cpp Q5 turbo model")
parser.add_argument("--vad-model", type=Path, help="Bundle the pinned Silero VAD model for offline speech detection")
parser.add_argument("--configuration", choices=["debug", "release"], default="release")
parser.add_argument("--jobs", default="4", type=int)
parser.add_argument("--binary", type=Path, help="Repackage a previously built local amanu executable")
opt = parser.parse_args()
# Keep the file names, byte counts and SHA-256 pins in sync with WhisperModelStore.swift.
models = [
    (opt.model, "ggml-large-v3-turbo-q5_0.bin", 574_041_195,
     "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
    (opt.vad_model, "ggml-silero-v6.2.0.bin", 885_098,
     "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987"),
]

def run(*cmd):
    subprocess.run(cmd, check=True, cwd=repo)
def sign(path, *args):
    run("codesign", "--verbose=4", "--force", "--sign", "-", "--timestamp=none", *args, path)

for source, name, size, expected in models:
    if source is None:
        continue
    if not source.is_file() or source.stat().st_size != size:
        raise SystemExit(f"Expected {size} bytes for {name}. See WhisperModelStore.swift.")
    digest = hashlib.sha256()
    with source.open("rb") as model:
        for chunk in iter(lambda: model.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected:
        raise SystemExit(f"Incorrect digest for {name}. See WhisperModelStore.swift.")
build = ["swift", "build", "--disable-automatic-resolution", "-c", opt.configuration, "-j", str(opt.jobs)]
if opt.binary:
    binary = opt.binary.resolve(strict=True)
else:
    run(*build)
    binary = Path(subprocess.check_output([*build, "--show-bin-path"], cwd=repo, text=True).strip()) / "amanu"
dist = repo / "dist"
dist.mkdir(exist_ok=True)
target = dist / "MeetFlow.app"
# Stage away from file providers, which may set Finder metadata during signing.
with tempfile.TemporaryDirectory(prefix="meetflow-package-") as build_dir:
    app = Path(build_dir) / "MeetFlow.app"
    contents = app / "Contents"
    frameworks = contents / "Frameworks"
    resources = contents / "Resources"
    for folder in (frameworks, resources, contents / "MacOS"):
        folder.mkdir(parents=True)
    shutil.copy2(binary, contents / "MacOS" / "MeetFlow")
    info = {
        "CFBundleIdentifier": "local.meetflow.mac", "CFBundleExecutable": "MeetFlow",
        "CFBundleIconFile": "MeetFlow.icns", "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "0.1.10", "CFBundleVersion": "11",
        "CFBundleName": "MeetFlow", "CFBundleDisplayName": "MeetFlow",
        "LSMinimumSystemVersion": "14.4", "NSHighResolutionCapable": True,
        "NSSupportsAutomaticTermination": False, "NSSupportsSuddenTermination": False,
        "NSMicrophoneUsageDescription": "Record your microphone as the local track of an approved meeting.",
        "NSScreenCaptureUsageDescription": "Detect presentations in the recorded meeting window and include selected still images with your Codex recap.",
        "NSAudioCaptureUsageDescription": "Capture the selected meeting app. The sound test uses a short system-wide sample that is immediately deleted.",
    }
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    (contents / "PkgInfo").write_bytes(b"APPL????")
    shutil.copy2(repo / "Resources/Amanu.icns", resources / "MeetFlow.icns")
    for item in ["LICENSE", "THIRD-PARTY-NOTICES.md", "WORKFLOW.md"]:
        shutil.copy2(repo / item, resources / item)
    licenses = resources / "Licenses"
    shutil.copytree(repo / "Resources/Licenses", licenses)
    for src, name in [
        ("swift-argument-parser/LICENSE.txt", "swift-argument-parser"),
        ("FluidAudio/LICENSE", "FluidAudio"),
        ("FluidAudio/ThirdPartyLicenses/fastcluster-LICENSE.md", "fastcluster"),
        ("FluidAudio/ThirdPartyLicenses/vbx-LICENSE.md", "vbx"),
        ("Sparkle/LICENSE", "Sparkle"),
        ("Sparkle/Vendor/ed25519-sparkle/license.txt", "ed25519-sparkle"),
    ]:
        shutil.copy2(repo / ".build/checkouts" / src, licenses / (name + "-LICENSE"))
    for source, name, _, _ in models:
        if source is not None:
            (resources / "Models").mkdir(exist_ok=True)
            shutil.copyfile(source, resources / "Models" / name)
    for name in ["CTranscribe", "whisper", "Sparkle"]:
        paths = list((repo / ".build/artifacts").glob(f"*/**/macos-arm64_x86_64/{name}.framework"))
        src = next(p for p in paths if "extract" not in p.parts)
        fw = frameworks / src.name
        shutil.copytree(src, fw, symlinks=True)
        if name == "Sparkle":
            # Never run Amanu's update agent in this fork.
            base = fw / "Versions/B"
            shutil.rmtree(base / "XPCServices")
            (fw / "XPCServices").unlink(missing_ok=True)
            sign(base / "Autoupdate")
            sign(base / "Updater.app")
        sign(fw)
    entitlements = Path(build_dir) / "local.entitlements"
    entitlements.write_bytes(plistlib.dumps({"com.apple.security.device.audio-input": True}))
    # Finder and file providers may add icon metadata inside Documents.
    # Remove only these signing-incompatible attributes from the staged copy.
    for attr in ("com.apple.FinderInfo", "com.apple.ResourceFork"):
        subprocess.run(["/usr/bin/xattr", "-dr", attr, app],
                       stderr=subprocess.DEVNULL, check=False)
    sign(app, "--identifier", info["CFBundleIdentifier"], "--entitlements", entitlements)
    run("codesign", "--verify", "--deep", "--strict", app)
    run(contents / "MacOS" / "MeetFlow", "--help")
    if target.exists():
        if target.is_symlink() or not (target / "Contents/MacOS/MeetFlow").is_file():
            raise SystemExit("Refusing to overwrite an unrelated app bundle")
        previous = Path(build_dir) / "previous.app"
        target.rename(previous)
        try:
            app.rename(target)
        except Exception:
            previous.rename(target)
            raise
    else:
        app.rename(target)
    print(target)
