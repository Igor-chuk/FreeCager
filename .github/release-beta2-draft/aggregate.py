"""Assemble the four explicitly reviewed artifact IDs, then create a draft only."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import zipfile


REPO = "Igor-chuk/FreeCager"
SOURCE = "0f3d1040c983f09430a6bca2425bcb85db6e9c91"
VERSION = "0.0.1-beta.2"
REPO_ID = 1484919548
MANIFEST = Path(__file__).with_name("verified-artifacts.json")
FORGE = f"FreeCager-{VERSION}-Forge-MCP.zip"
RELEASE_NAME = f"FreeCager {VERSION}"
PREFIX = f"repos/{REPO}"
FROM_RUN = {
    49745133239: "release-build/0.0.1-beta.2",
    49754299074: "release-build/0.0.1-beta.2-linux-recovery",
}


def gh(*args, check=True, **kwargs):
    return subprocess.run(["gh", *args], check=check, **kwargs)


def api(path):
    return json.loads(gh("api", f"{PREFIX}/{path}", capture_output=True).stdout)


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def release_preflight():
    existing = gh(
        "api", "--paginate", f"{PREFIX}/releases",
        "--jq", f'.[] | select(.tag_name=={json.dumps(VERSION)}) | .id',
        capture_output=True, text=True,
    )
    if existing.stdout.strip():
        raise SystemExit("A release/draft already uses this version; not overwriting.")
    tag = gh("api", f"{PREFIX}/git/ref/tags/{VERSION}", check=False, capture_output=True)
    if tag.returncode == 0:
        ref = json.loads(tag.stdout)
        if (ref["object"]["sha"], ref["object"]["type"]) != (SOURCE, "commit"):
            raise SystemExit("A preexisting tag cannot be confirmed at the requested commit.")
    elif b"HTTP 404" not in tag.stderr:
        raise SystemExit(f"Could not verify tag absence: {tag.stderr.decode(errors='replace')}")


def assert_binary(buf, variant):
    if variant == "linuxbsd-x86_64":
        h = buf.read(64)
        assert h.startswith(b"\x7fELF\x02\x01") and struct.unpack_from("<H", h, 18)[0] == 62
    elif variant == "windows-x86_64":
        h = buf.read(64)
        assert h.startswith(b"MZ")
        buf.seek(struct.unpack_from("<I", h, 60)[0])
        assert buf.read(6) == b"PE\0\0\x64\x86"
    else:
        mach, cpu = struct.unpack("<II", buf.read(8))
        arch = {"macos-x86_64": 0x01000007, "macos-arm64": 0x0100000C}[variant]
        assert mach == 0xFEEDFACF and cpu == arch, (variant, hex(mach), hex(cpu))


def verify_platform_zip(path, variant):
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        assert len(names) == len(set(names))
        assert z.testzip() is None
        text = z.read("START-HERE.txt").decode("utf-8").splitlines()
        platform, arch = variant.rsplit("-", 1)
        assert text[0] == f"FreeCager {VERSION} | {platform} {arch}", text[0]
        assert f"Source: {SOURCE}" in text
        if platform == "linuxbsd":
            executables = ["FreeCager", "export_templates/linux_release.x86_64"]
        elif platform == "windows":
            executables = [
                "FreeCager.exe", "FreeCager.console.exe",
                "export_templates/windows_release_x86_64.exe",
                "export_templates/windows_release_x86_64.console.exe",
            ]
        else:
            assert platform == "macos"
            info = plistlib.loads(z.read("FreeCager.app/Contents/Info.plist"))
            assert info["FreeCagerReleaseVersion"] == VERSION
            assert info["CFBundleShortVersionString"] == VERSION.split("-")[0]
            assert info["CFBundleVersion"] == VERSION.rsplit(".", 1)[1]
            assert info["LSArchitecturePriority"] == [arch]
            with zipfile.ZipFile(io.BytesIO(z.read("export_templates/macos_release.zip"))) as t:
                entries = [n for n in t.namelist() if n.endswith(f"/MacOS/godot_macos_release.{arch}")]
                assert len(entries) == 1, entries
                with t.open(entries[0]) as f:
                    assert_binary(f, variant)
            executables = ["FreeCager.app/Contents/MacOS/FreeCager"]
        for name in executables:
            with z.open(name) as f:
                assert_binary(f, variant)


def verified_workflow(job, spec):
    assert job["id"] == spec["job"] and job["name"] == spec["label"]
    assert job["run_id"] == spec["run"] and job["head_sha"] == spec["head"]
    assert job["status"] == "completed" and job["conclusion"] == "success"
    statuses = {t["name"]: t["conclusion"] for t in job["steps"]}
    required = [
        "Verify the release source and install SCons",
        "Compile desktop editor and matching release template",
        "Verify native editor and template and smoke-test exported pack",
        "Run Forge geometry regressions in the freshly built editor",
        "Package native editor, matching template and Forge/MCP installer",
    ]
    if spec["variant"] == "linuxbsd-x86_64":
        required += [
            "Verify native GUI edge-chain workflow at a physical 1280x720",
            "Verify editor version through the actual footer and rendered image",
        ]
    assert all(statuses.get(name) == "success" for name in required), statuses


def extract_one(spec, scratch, out, run_jobs):
    key, variant = spec["id"], spec["variant"]
    joblist = run_jobs[spec["run"]]
    jobs = [j for j in joblist if j["id"] == spec["job"]]
    assert len(jobs) == 1
    verified_workflow(jobs[0], spec)
    artifact = api(f"actions/artifacts/{key}")
    assert artifact["id"] == key and artifact["name"] == spec["name"], artifact
    assert artifact["expired"] is False
    assert artifact["digest"] == spec["digest"] and artifact["size_in_bytes"] == spec["size"]
    origin = artifact["workflow_run"]
    assert origin["id"] == spec["run"] and origin["head_sha"] == spec["head"]
    assert origin["repository_id"] == REPO_ID
    assert origin["head_branch"] == FROM_RUN[spec["run"]]
    raw = scratch / f"{key}.zip"
    with raw.open("wb") as stream:
        gh("api", f"{PREFIX}/actions/artifacts/{key}/zip", stdout=stream)
    assert raw.stat().st_size == spec["size"]
    assert f"sha256:{sha(raw)}" == spec["digest"], f"Outer artifact digest mismatch for {variant}"

    engine = f"FreeCager-{VERSION}-{variant}.zip"
    with zipfile.ZipFile(raw) as z:
        names = z.namelist()
        assert len(names) == len(set(names)), "Duplicated artifact entries"
        receipt = z.read("RELEASE-BUILD.txt").decode("utf-8").splitlines()
        platform, arch = variant.rsplit("-", 1)
        assert receipt[:3] == [RELEASE_NAME, f"Source: {SOURCE}", f"Target: {platform} {arch}"]
        lines = z.read("SHA256SUMS.txt").decode("ascii").splitlines()
        sums = {}
        for line in lines:
            m = re.fullmatch(r"([0-9a-f]{64})  ([A-Za-z0-9_.-]+\.zip)", line)
            assert m is not None, "Unexpected checksum line"
            digest, name = m.groups()
            assert name not in sums
            sums[name] = digest
        assert set(sums) == {engine, FORGE}
        for name in (engine, FORGE):
            extracted = scratch / f"{key}-{name}"
            with z.open(name) as q, extracted.open("wb") as f:
                shutil.copyfileobj(q, f)
            assert sha(extracted) == sums[name], f"Inner digest mismatch for {name}"
            final = out / name
            if final.exists():
                assert name == FORGE and sha(final) == sums[name], "Forge ZIP differs across platforms"
                extracted.unlink()
            else:
                extracted.rename(final)
    raw.unlink()
    verify_platform_zip(out / engine, variant)
    print(f"Verified {variant}: run {spec['run']}, job {spec['job']}, artifact {key}, {sums[engine]}", flush=True)


def assemble(root):
    assert os.environ["GITHUB_REPOSITORY"] == REPO
    assert re.fullmatch(r"[a-f0-9]{40}", SOURCE)
    version = api(f"contents/FREECAGER_VERSION?ref={SOURCE}")
    assert base64.b64decode(version["content"]).decode("ascii") == VERSION + "\n"
    anchors = json.loads(MANIFEST.read_text())
    assert len(anchors) == 4 and len({s["id"] for s in anchors}) == 4
    assert {s["variant"] for s in anchors} == {"linuxbsd-x86_64","windows-x86_64","macos-arm64","macos-x86_64"}
    release_preflight()
    jobs = {}
    for run in FROM_RUN:
        info = api(f"actions/runs/{run}")
        spec = next(a for a in anchors if a["run"] == run)
        assert info["id"] == run and info["repository"]["id"] == REPO_ID
        assert info["head_sha"] == spec["head"] and info["head_branch"] == FROM_RUN[run]
        assert info["status"] == "completed"
        assert info["event"] == "push"
        run_jobs = api(f"actions/runs/{run}/jobs?filter=latest&per_page=100")
        assert run_jobs["total_count"] <= 100
        jobs[run] = run_jobs["jobs"]
    scratch = root / "incoming"
    out = root / "release-assets"
    scratch.mkdir()
    out.mkdir()
    for spec in anchors:
        extract_one(spec, scratch, out, jobs)
    assert not list(scratch.iterdir())
    artifacts = sorted(out.glob("*.zip"))
    assert len(artifacts) == 5
    with zipfile.ZipFile(out / FORGE) as z:
        assert z.testzip() is None
        assert {"LICENSE.txt", "editor_mcp/forge.py", "editor_mcp/install.py",
                "editor_mcp/addons/cage_forge/fillet.gd"}.issubset(z.namelist())
    sums = "".join(f"{sha(p)}  {p.name}\n" for p in artifacts)
    checksum = out / "SHA256SUMS.txt"
    checksum.write_text(sums, encoding="ascii")
    print(sums, end="", flush=True)
    return artifacts + [checksum]


def create_draft(root, artifacts):
    release_preflight()
    notes = root / "notes.md"
    notes.write_text(
        f"# {RELEASE_NAME}\n\nNative Forge modeling in FreeCager and its local MCP: curved lofts, connected edge fillets, "
        "offscreen previews and controlled camera framing.\n\n"
        "- Editors and matching release templates: Linux x86_64, Windows x86_64, macOS Apple Silicon and macOS Intel.\n"
        "- The optional Forge/MCP installer is a separate ZIP. The editor displays the FreeCager release version; "
        "the project and extension API remain compatible with Godot 4.7.2.\n"
        "- Verify downloads using SHA256SUMS.txt. Windows beta binaries are unsigned; macOS apps are ad-hoc signed, "
        "not notarized. CI verified headless exported packs and Forge geometry, not physical GPU performance.\n\n"
        f"Built from {SOURCE}.\n",
        encoding="utf-8",
    )
    gh("release", "create", VERSION, "-R", REPO, "--title", RELEASE_NAME, "--target", SOURCE,
       "--draft", "--prerelease", "--notes-file", str(notes), *(str(p) for p in artifacts))
    releases = [a for a in api("releases?per_page=100") if a["tag_name"] == VERSION]
    assert len(releases) == 1, "Could not uniquely read back the draft"
    info = api(f"releases/{releases[0]['id']}")
    assert info["tag_name"] == VERSION and info["target_commitish"] == SOURCE and info["name"] == RELEASE_NAME
    assert info["draft"] is True and info["prerelease"] is True
    identifiers = {a["name"]: int(a["size"]) for a in info["assets"]}
    assert len(identifiers) == len(info["assets"]) == len(artifacts) == 6
    assert identifiers == {p.name: p.stat().st_size for p in artifacts}, info
    digests = {a["name"]: a.get("digest") for a in info["assets"]}
    assert info["draft"] and info["prerelease"] and not info.get("published_at")
    for p in artifacts:
        expected = f"sha256:{sha(p)}"
        observed = digests[p.name]
        if observed is not None:
            assert observed == expected, f"Draft upload checksum mismatch: {p.name}"
        else:
            verify = root / "verify" / p.name
            verify.parent.mkdir(exist_ok=True)
            gh("release", "download", VERSION, "-R", REPO, "--pattern", p.name, "--dir", str(verify.parent))
            assert f"sha256:{sha(verify)}" == expected
            verify.unlink()
    print(f"DRAFT VERIFIED: {info['html_url']}\nTarget: {SOURCE}\nAssets: {json.dumps(identifiers,sort_keys=True)}")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
        f.write(f"[Verified unpublished {RELEASE_NAME} draft]({info['html_url']})\n\nTarget: `{SOURCE}`\n\n")
        f.write(f"All {len(artifacts)} attached assets verified by SHA-256.\n")


if __name__ == "__main__":
    root = Path(os.environ["RUNNER_TEMP"]) / "beta2-draft"
    root.mkdir()
    create_draft(root, assemble(root))
