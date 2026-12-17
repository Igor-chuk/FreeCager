"""Linux: actual FileAccess short writes without filling the disk, using RLIMIT_FSIZE."""
from pathlib import Path
import resource
import signal
import struct
import subprocess
import sys
import tempfile
import wave

ENGINE = Path(sys.argv[1]).resolve()
PROJECT = Path(__file__).resolve().parent


def capture(parent, frames, limit=None):
    parent.mkdir()

    def cap_file():
        resource.setrlimit(resource.RLIMIT_FSIZE, (limit, limit))
        signal.signal(signal.SIGXFSZ, signal.SIG_IGN)

    run = subprocess.run(
        [str(ENGINE), "--path", str(PROJECT), "--audio-driver", "Dummy",
         "--fixed-fps", "24", "--write-movie", str(parent / "shot.exr"),
         "--quit-after", str(frames)],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60,
        preexec_fn=cap_file if limit else None, restore_signals=not limit, check=False,
    )
    return run, parent / "shot.frames"


def assert_wav(take, frames):
    wav = take / "shot.wav"
    b = wav.read_bytes()
    assert len(b) == 44 + frames * 16000, (wav, len(b), frames)
    assert struct.unpack_from("<I", b, 4)[0] == len(b) - 8
    assert struct.unpack_from("<I", b, 40)[0] == len(b) - 44
    with wave.open(str(wav), "rb") as stream:
        assert stream.getnchannels() == 2 and stream.getsampwidth() == 4
        assert stream.getnframes() == frames * 2000


with tempfile.TemporaryDirectory(prefix="freecager-short-write-") as root:
    root = Path(root)
    baseline, take = capture(root / "baseline", 1)
    assert baseline.returncode == 0, baseline.stdout
    reference = (take / "shot00000000.exr").read_bytes()
    assert_wav(take, 1)
    for limit in [45000, 45500, 46000, 46500, 46800, len(reference) + 32]:
        run, take = capture(root / f"capped-{limit}", 1, limit)
        video = take / "shot00000000.exr"
        if limit < len(reference):
            assert run.returncode != 0 and "0 frames at 24 FPS" in run.stdout, run.stdout
            assert "Cannot write a complete OpenEXR" in run.stdout and "Done recording movie" not in run.stdout, run.stdout
            assert video.stat().st_size <= limit
            assert "Completed image frames: 0" in (take / "INCOMPLETE.txt").read_text()
            assert_wav(take, 0)
        else:
            assert run.returncode == 0 and "1 frames at 24 FPS" in run.stdout, run.stdout
            assert video.read_bytes() == reference
            assert_wav(take, 1)
        print(f"PASS video cap {limit}, reference bytes {len(reference)}, exit {run.returncode}")

    run, take = capture(root / "capped-audio", 12, 100000)
    assert run.returncode != 0 and "6 frames at 24 FPS" in run.stdout, run.stdout
    assert "Cannot write a complete movie audio block" in run.stdout, run.stdout
    assert_wav(take, 6)
    assert [p.name for p in sorted(take.glob("*.exr"))] == [f"shot{i:08d}.exr" for i in range(6)]
    assert "Completed image frames: 6" in (take / "INCOMPLETE.txt").read_text()
    print("PASS 100000-byte WAV cap: six complete frames and exactly 12000 aligned stereo samples")
