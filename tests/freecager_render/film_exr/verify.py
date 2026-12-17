"""Verify the native output with standard EXR headers and an independent decoder."""
from array import array
import json
import math
from pathlib import Path
import struct
import subprocess
import sys
import wave

WIDTH, HEIGHT, FPS, FRAMES = 320, 180, 24, 12
PRIMARIES = (.64, .33, .30, .60, .15, .06, .3127, .329)
WITNESSES = [(39 + 78 * i, 27) for i in range(4)]


def exr_header(path):
    data = path.read_bytes()
    assert data[:4] == b"v/1\x01", path
    offset = 8
    attributes = {}

    def text():
        nonlocal offset
        end = data.index(b"\x00", offset)
        result = data[offset:end].decode("ascii")
        offset = end + 1
        return result

    while data[offset] != 0:
        key, kind = text(), text()
        size = struct.unpack_from("<I", data, offset)[0]
        offset += 4
        attributes[key] = (kind, data[offset:offset+size])
        offset += size
    assert attributes["framesPerSecond"] == ("rational", struct.pack("<iI", FPS, 1)), attributes
    kind, body = attributes["chromaticities"]
    assert kind == "chromaticities"
    assert all(abs(a-b) < 1e-6 for a,b in zip(struct.unpack("<8f", body), PRIMARIES))
    assert struct.unpack("<4i", attributes["dataWindow"][1]) == (0, 0, WIDTH-1, HEIGHT-1)
    _, body = attributes["channels"]
    p = 0
    channels = {}
    while body[p] != 0:
        q = body.index(b"\x00", p)
        name = body[p:q].decode("ascii")
        channel_type = struct.unpack_from("<i", body, q+1)[0]
        assert channel_type in (1, 2), (name, channel_type)
        channels[name] = channel_type
        p = q + 17
    assert set(channels) >= {"R","G","B"}


def decoded(path):
    raw = subprocess.check_output(["ffmpeg","-v","error","-threads","1","-apply_trc","linear",
        "-i",str(path),"-frames:v","1","-an","-threads","1","-c:v","rawvideo","-pix_fmt","gbrapf32le","-f","rawvideo","-"])
    result = array("f")
    result.frombytes(raw)
    if sys.byteorder == "big":
        result.byteswap()
    assert len(result) == WIDTH * HEIGHT * 4 and all(math.isfinite(x) for x in result)
    return result


def audio(path):
    with wave.open(str(path), "rb") as wav:
        assert wav.getframerate() == 48000 and wav.getnchannels() == 2 and wav.getsampwidth() == 4
        assert wav.getnframes() == FRAMES * 48000 // FPS, wav.getnframes()
        data = wav.readframes(wav.getnframes())
        assert any(data), "No test tone in recorded WAV"
        return data


def main():
    snapshots = Path(sys.argv[1])
    directory = snapshots / "shot.frames"
    images = sorted(directory.glob("shot*.exr"))
    assert [p.name for p in images] == [f"shot{i:08d}.exr" for i in range(FRAMES)]
    for p in images:
        exr_header(p)
    sample_rows = []
    plane_size = WIDTH * HEIGHT
    for i in [3, 10]:
        raw = decoded(images[i])
        reference = json.loads((snapshots / f"readback-{i:03d}.json").read_text())
        assert reference["hdr"]
        actual = []
        for (x,y), target in zip(WITNESSES, reference["pixels"]):
            s = y * WIDTH + x
            found = (raw[2*plane_size+s], raw[s], raw[plane_size+s]) # GBR planar.
            assert max(abs(a-b) for a,b in zip(found, target[:3])) == 0.0, (found,target)
            actual.append(found)
        assert max(actual[2]) > 4 and 0 < min(actual[0]) < .02, actual
        sample_rows.append((i,actual))
    before = decoded(images[3])
    after = decoded(images[10])
    assert sum(abs(a-b) > .02 for a,b in zip(before, after)) > 300, "The film must not repeat a still"
    exr_audio = audio(directory/"shot.wav")
    if len(sys.argv) > 2:
        sdr_audio = audio(Path(sys.argv[2])/"shot.wav")
        sample_count = FRAMES * 48000 // FPS * 2
        diff_sq = sum((x[0]-y[0])**2 for x,y in zip(struct.iter_unpack("<i",exr_audio),struct.iter_unpack("<i",sdr_audio)))
        assert math.sqrt(diff_sq/sample_count)/2**31 < .0002, "SDR and HDR audio differ in timing or content"
    print("PASS 12 native float frames, exact independent decoder readback, RGB primaries, 24/1 headers, motion and 24000 stereo audio frames")
    print("PIXELS",sample_rows)


if __name__ == "__main__":
    main()
