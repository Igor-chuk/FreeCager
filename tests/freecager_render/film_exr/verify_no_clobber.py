"""Exercise the real Movie Maker with protected output and ordinary legacy PNG output."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import wave

ENGINE = Path(sys.argv[1]).resolve()
PROJECT = Path(__file__).resolve().parent
SENTINEL = b"External writer: keep this file"
EXR_MAGIC = b"v/1\x01"


def command(path, fps=24, frames=12, args=()):
    return [str(ENGINE), "--path", str(PROJECT), "--audio-driver", "Dummy",
            "--fixed-fps", str(fps), "--write-movie", str(path),
            "--quit-after", str(frames), "--", *args]


def check(path, success, *, contains=(), **kwargs):
    run = subprocess.run(command(path, **kwargs), stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True, timeout=60, check=False)
    assert (run.returncode == 0) == success, (path, run.returncode, run.stdout)
    assert all(value in run.stdout for value in contains), (path, contains, run.stdout)
    return run.stdout


def sample_count(path):
    with wave.open(str(path), "rb") as wav:
        assert wav.getframerate() == 48000
        assert wav.getnchannels() == 2 and wav.getsampwidth() == 4
        return wav.getnframes()


def snapshot(path):
    return {entry.name: entry.read_bytes() for entry in path.iterdir() if entry.is_file()}


with tempfile.TemporaryDirectory(prefix="freecager-film-") as root:
    root = Path(root)
    for stem, number in ((".hidden", 0), ("gap", 31)):
        previous = root / f"{stem}{number:08d}.exr"
        previous.write_bytes(SENTINEL)
        check(root / f"{stem}.exr", False, contains=("already exist",))
        assert previous.read_bytes() == SENTINEL
        assert not (root / f"{stem}.frames").exists()
    print("PASS old hidden and gapped frames preserved")

    existing = root / "existing.frames"
    existing.mkdir()
    wav = existing / "existing.wav"
    wav.write_bytes(SENTINEL)
    check(root / "existing.exr", False, contains=("fresh OpenEXR sequence directory",))
    assert snapshot(existing) == {wav.name: SENTINEL}
    print("PASS existing WAV in reserved directory preserved")

    check(root / ".fresh.exr", True, frames=2, contains=("2 frames at 24 FPS", ".fresh.frames"))
    assert sample_count(root / ".fresh.frames/.fresh.wav") == 4000
    check(root / "missing/shot.exr", False, contains=("Cannot open the OpenEXR output directory",))
    assert not (root / "missing").exists()
    print("PASS first hidden take and missing destination")

    take = root / "shot.frames"
    check(root / "shot.exr", True, contains=("12 frames at 24 FPS", "shot.frames"))
    complete = snapshot(take)
    assert len(complete) == 13 and sample_count(take / "shot.wav") == 24000
    check(root / "shot.exr", False)
    assert snapshot(take) == complete
    check(root / "shot.png", True, fps=29, frames=5)
    assert sample_count(root / "shot.wav") == 8275
    assert snapshot(take) == complete
    check(root / "shot.png", True, fps=24, frames=2, contains=("2 frames at 24 FPS",))
    assert (root / "shot00000001.png").is_file() and sample_count(root / "shot.wav") == 4000
    legacy = snapshot(root)
    check(root / "shot.exr", False)
    assert snapshot(root) == legacy and snapshot(take) == complete
    prior_wav = root / "sdr-first.wav"
    check(root / "sdr-first.png", True, fps=29, frames=5)
    prior_audio = prior_wav.read_bytes()
    check(root / "sdr-first.exr", True, frames=2)
    assert prior_wav.read_bytes() == prior_audio
    assert sample_count(root / "sdr-first.frames/sdr-first.wav") == 4000
    print("PASS same EXR/PNG stem separated and PNG rerenders unchanged")

    flat = root / "prior-flat"
    flat.mkdir()
    for stem, offsets in (("visible", [0, 1, 2]), (".hidden-gap", [7, 42])):
        for number in offsets:
            shutil.copyfile(take / "shot00000000.exr", flat / f"{stem}{number:08d}.exr")
        shutil.copyfile(take / "shot.wav", flat / f"{stem}.wav")
        old_png = flat / f"{stem}00000000.png"
        old_png.write_bytes(SENTINEL)
        before = snapshot(flat)
        check(flat / f"{stem}.png", False, frames=5, fps=29, contains=("existing flat OpenEXR take",))
        assert snapshot(flat) == before
    # Similar spelling alone does not turn a non-EXR file into an old take.
    shutil.copyfile(take / "shot.wav", flat / "ordinary.wav")
    false_match = flat / "ordinary00000007.exr"
    false_match.write_bytes(SENTINEL)
    check(flat / "ordinary.png", True, frames=5, fps=29)
    assert sample_count(flat / "ordinary.wav") == 8275
    assert false_match.read_bytes() == SENTINEL
    print("PASS old flat EXR audio survives same-stem PNG, including hidden and gapped frames")

    late = root / "late.frames"
    intruder = late / "late00000001.exr"
    check(root / "late.exr", False, args=(f"--inject-existing={intruder}",),
          contains=("Cannot create movie frame", "is incomplete", "1 frames at 24 FPS"))
    assert intruder.read_bytes() == SENTINEL
    assert (late / "late00000000.exr").read_bytes()[:4] == EXR_MAGIC
    assert snapshot(late).keys() == {intruder.name, "late00000000.exr", "late.wav", "INCOMPLETE.txt"}
    assert sample_count(late / "late.wav") == 2000
    print("PASS frame appeared during recording; foreign bytes and prior A/V preserved")

    interrupted = root / "interrupted.frames"
    check(root / "interrupted.exr", False, args=("--discard-hdr",),
          contains=("lost its HDR viewport", "0 frames at 24 FPS", "Use a new output name"))
    assert not list(interrupted.glob("*.exr"))
    assert sample_count(interrupted / "interrupted.wav") == 0
    partial = root / "partial.frames"
    check(root / "partial.exr", False, args=("--drop-hdr-after=3",),
          contains=("lost its HDR viewport", "3 frames at 24 FPS"))
    assert len(list(partial.glob("*.exr"))) == 3
    assert sample_count(partial / "partial.wav") == 6000
    check(root / "restart.exr", True, frames=2)
    assert sample_count(root / "restart.frames/restart.wav") == 4000
    print("PASS HDR loss at start and mid-shot; output counts and audio correct, new take works")

    request = root / "parallel.exr"
    processes = []
    try:
        for i in range(2):
            processes.append(subprocess.Popen(command(request), stdout=subprocess.PIPE,
                                               stderr=subprocess.STDOUT, text=True))
        results = [(process.communicate(timeout=60)[0], process.returncode)
                   for process in processes]
        assert sum(status == 0 for _, status in results) == 1, results
        assert any("fresh OpenEXR sequence directory" in log for log, status in results if status), results
    finally:
        for process in processes:
            if process.poll() is None:
                process.kill()
                process.wait()
    parallel = root / "parallel.frames"
    assert len(list(parallel.glob("*.exr"))) == 12
    assert sample_count(parallel / "parallel.wav") == 24000
    print("PASS two simultaneous recorders; only one complete 12-frame sequence")
