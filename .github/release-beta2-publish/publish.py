"""Append Russian notes to the one reviewed FreeCager draft and publish it."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time


REPO = "Igor-chuk/FreeCager"
API = f"repos/{REPO}"
VERSION = "0.0.1-beta.2"
TITLE = f"FreeCager {VERSION}"
SOURCE = "0f3d1040c983f09430a6bca2425bcb85db6e9c91"
APPROVED_RELEASE_ID = 484541227
DRAFT_URL = f"https://github.com/{REPO}/releases/tag/untagged-e93b04850bac395375e0"
PUBLIC_URL = f"https://github.com/{REPO}/releases/tag/{VERSION}"
ARCHIVES = {
  "FreeCager-0.0.1-beta.2-Forge-MCP.zip": {
    "size": 423911,
    "sha": "d60f10d5e1c1f6a518cf8e2937d87ee017ec93132758c8f6cf8c656c8a47b204"
  },
  "FreeCager-0.0.1-beta.2-linuxbsd-x86_64.zip": {
    "size": 124051600,
    "sha": "4ae659b1759ed822576ca37920a17b3153aefa5c77fd0f2ce1bfb4947f0b3f5d"
  },
  "FreeCager-0.0.1-beta.2-macos-arm64.zip": {
    "size": 95435220,
    "sha": "d0f95ddc361a1294994f24de8248146cc58e3b63aab96adc09ccddfbec132680"
  },
  "FreeCager-0.0.1-beta.2-macos-x86_64.zip": {
    "size": 100801497,
    "sha": "f68596bf9724d6b7cc37684cfc896a0cc146fd61729997a50191eec2b523c52f"
  },
  "FreeCager-0.0.1-beta.2-windows-x86_64.zip": {
    "size": 105028765,
    "sha": "57d439fb38bb0e3e2bd7d79a58c35c6345160fc1c8a04deb49be3a69cd4f8cf1"
  }
}
MANIFEST = "".join(f"{ARCHIVES[k]['sha']}  {k}\n" for k in sorted(ARCHIVES)).encode("ascii")
ARCHIVES["SHA256SUMS.txt"] = {"size": len(MANIFEST), "sha": hashlib.sha256(MANIFEST).hexdigest()}

RUSSIAN = """## Описание на русском

**FreeCager 0.0.1-beta.2** добавляет Forge — рабочее пространство для 3D-моделирования прямо в редакторе. Модель можно делать вручную или через локальный Editor MCP.

- **Геометрия.** Редактируемые профили и лофты по сечениям, кривые между выбранными сечениями с сохранением прямых участков и многосегментные фаски на цепочках рёбер. Черновик можно посмотреть до применения правки.
- **Материалы и кадр.** PBR-материалы и шейдеры, предпросмотр штатным рендерером FreeCager, точная установка камеры и снимки заданного размера. Исходная геометрия сохраняется в сцене; готовую модель можно экспортировать в GLB.
- **Editor MCP.** Локальный доступ к сценам, ресурсам и скриптам в рамках выданных разрешений. Forge возвращает актуальную ревизию, проверяет её перед правкой и поддерживает предпросмотр и отмену изменений.

### Сборки

Готовы редактор и релизный шаблон экспорта для **Windows x86_64**, **Linux x86_64**, **macOS Apple Silicon** и **macOS Intel**. Установщик Forge/Editor MCP лежит в отдельном ZIP. Для проверки архивов используй `SHA256SUMS.txt`.

Номер поставки FreeCager — **0.0.1-beta.2**; в основе остаётся совместимость проектов и расширений с **Godot 4.7.2**. Это бета: Windows-сборка не подписана, macOS-сборки имеют ad-hoc подпись без нотариализации. CI проверил запуск редактора и экспортированного проекта, геометрию Forge, а на Linux также живой интерфейс. Тесты не подтверждают производительность аппаратной трассировки лучей.
"""


def gh(*args, check=True, **kwargs):
    return subprocess.run(["gh", *args], check=check, **kwargs)


def api(path):
    return json.loads(gh("api", f"{API}/{path}", capture_output=True).stdout)


def patch(release_id, fields):
    response = gh(
        "api", "--method", "PATCH", "-H", "Content-Type: application/json", f"{API}/releases/{release_id}", "--input", "-",
        input=json.dumps(fields, ensure_ascii=False).encode("utf-8"), capture_output=True, check=False,
    )
    if response.returncode:
        raise SystemExit(response.stderr.decode("utf-8", errors="replace"))
    return json.loads(response.stdout)


def get_matching_release():
    records = gh(
        "api", "--paginate", f"{API}/releases",
        "--jq", (
            f'.[] | select(.html_url=={json.dumps(DRAFT_URL)} '
            f'or .tag_name=={json.dumps(VERSION)}) | .id'
        ),
        capture_output=True, text=True,
    )
    ids = records.stdout.splitlines()
    if len(ids) != 1 or not ids[0].isdigit():
        raise SystemExit("Cannot identify one existing release for the approved version.")
    return api(f"releases/{ids[0]}")


def root_asset_signature(release, verify_digests=False):
    inventory = {a["name"]: a for a in release["assets"]}
    assert len(inventory) == len(release["assets"]) == 6 and set(inventory) == set(ARCHIVES)
    result = []
    for name in sorted(inventory):
        a = inventory[name]
        expected = ARCHIVES[name]
        assert a["size"] == expected["size"] and a["state"] == "uploaded"
        digest = a.get("digest")
        if digest is not None:
            assert digest == f"sha256:{expected['sha']}", name
        elif verify_digests:
            with tempfile.TemporaryDirectory() as d:
                gh("release", "download", VERSION, "-R", REPO, "--pattern", name, "--dir", d)
                with (Path(d) / name).open("rb") as f:
                    assert hashlib.file_digest(f, "sha256").hexdigest() == expected["sha"], name
        result.append((name, a["id"], a["size"], digest))
    return result


def release_snapshot(release):
    assert release["name"] == TITLE and release["tag_name"] == VERSION
    assert release["target_commitish"] == SOURCE and release["prerelease"] is True
    assert release["id"] == APPROVED_RELEASE_ID
    return release


def check_draft(release):
    release_snapshot(release)
    assert release["draft"] is True  # A draft's provisional URL may change when its tag is edited.
    assert release.get("published_at") is None
    return release


def tag_commit():
    reply = gh("api", f"{API}/git/ref/tags/{VERSION}", check=False, capture_output=True)
    if reply.returncode != 0:
        if b"HTTP 404" in reply.stderr:
            return None
        raise SystemExit(reply.stderr.decode("utf-8", errors="replace"))
    node = json.loads(reply.stdout)["object"]
    for _ in range(6):
        if node["type"] == "commit":
            return node["sha"]
        if node["type"] == "tag":
            node = api(f"git/tags/{node['sha']}")["object"]
        else:
            break
    raise SystemExit("The version tag does not resolve to a commit.")


def main():
    assert os.environ["GITHUB_REPOSITORY"] == REPO
    before = api(f"releases/{APPROVED_RELEASE_ID}")
    assert before["id"] == APPROVED_RELEASE_ID and before["name"] == TITLE and before["draft"] is True
    assert before["prerelease"] is True and before["target_commitish"] == SOURCE
    assert before.get("published_at") is None
    release_id = before["id"]
    details = {k: before.get(k) for k in ("id","name","tag_name","target_commitish","draft","prerelease","html_url")}
    print("Approved draft observed:", json.dumps(details), flush=True)
    observed = before["body"]
    # A previous body-only PATCH may have succeeded before its response
    # failed validation. Resume that exact English+Russian text, never
    # append a second copy, and explicitly preserve all release fields.
    suffix = "\n\n" + RUSSIAN
    if isinstance(observed, str) and observed.endswith(suffix):
        english = observed[:-len(suffix)]
        edited_body = observed
    else:
        english = observed
        assert isinstance(english, str) and "\n## Описание на русском" not in english
        edited_body = english + suffix
    assert TITLE in english and SOURCE in english
    original_assets = root_asset_signature(before, verify_digests=True)
    assert tag_commit() in (None, SOURCE), "The version tag points to another revision."
    edited_fields = {
        "tag_name": VERSION, "target_commitish": SOURCE, "name": TITLE,
        "prerelease": True, "draft": True, "body": edited_body,
    }
    # Re-read by ID: GitHub's mutation response may omit/change provisional
    # draft metadata even though the persisted draft is correct.
    patch(release_id, edited_fields)
    edited = check_draft(api(f"releases/{release_id}"))
    assert edited["id"] == release_id and edited["body"] == edited_body
    assert root_asset_signature(edited) == original_assets
    latest = check_draft(get_matching_release())
    assert latest["id"] == release_id and latest["body"] == edited_body
    assert root_asset_signature(latest) == original_assets
    assert tag_commit() in (None, SOURCE), "The version tag changed during editing."
    print(f"Verified the original English notes ({len(english)} chars) and the appended Russian section.", flush=True)

    # The user approved removing draft, not making a stable release.
    patch(release_id, dict(edited_fields, draft=False))
    published = release_snapshot(api(f"releases/{release_id}"))
    assert published["id"] == release_id and published["draft"] is False
    assert published["published_at"] and published["html_url"] == PUBLIC_URL
    assert published["body"] == edited_body
    assert published["body"][:len(english)] == english
    assert root_asset_signature(published) == original_assets
    for _ in range(16):
        present = tag_commit()
        if present is not None:
            break
        time.sleep(1)
    assert present == SOURCE, "The published ref does not resolve to the verified source."
    print(f"PUBLISHED AND VERIFIED: {PUBLIC_URL}", flush=True)
    print(f"Release ID: {release_id}; version: {VERSION}; prerelease=true; draft=false; target: {present}")
    print(f"Published at: {published['published_at']}; English preserved; Russian appended; six assets unchanged.")
    for name, asset, size, digest in original_assets:
        print(f"{name}: ID {asset}, {size} bytes, sha256:{ARCHIVES[name]['sha']}")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
        f.write(f"[Published {TITLE} prerelease]({PUBLIC_URL})\n\n")
        f.write(f"Target: {SOURCE}; original English preserved, Russian appended, six verified assets unchanged.\n")


if __name__ == "__main__":
    main()
