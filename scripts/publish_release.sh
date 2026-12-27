#!/usr/bin/env bash
# Publish built fancyss packages in packages/ to GitHub Releases and refresh
# lightweight dual-channel index packages/release-index.json (also uploaded to the Release).
#
# Usage:
#   ./scripts/publish_release.sh --prerelease [--tag 3.7.0] [--title "fancyss 3.7.0"] [--dry-run] [--skip-gh]
#   ./scripts/publish_release.sh --stable     [--tag 3.7.2] [--title "fancyss 3.7.2"] [--dry-run] [--skip-gh]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="$REPO_ROOT/packages"
MANIFEST_FILE="$PKG_DIR/release-manifest.json"
INDEX_FILE="$PKG_DIR/release-index.json"
LEGACY_VER_FILE="$PKG_DIR/version.json.js"
REPO_SLUG="${FSS_GH_REPO:-hq450/fancyss}"

CHANNEL=""
TAG_OVERRIDE=""
TITLE_OVERRIDE=""
NOTES_FILE=""
DRY_RUN=0
SKIP_GH=0

usage() {
	cat <<-'EOF'
	Usage: scripts/publish_release.sh (--prerelease | --stable) [options]
	  --prerelease         Mark this GitHub Release as Pre-release and update index.prerelease
	  --stable             Mark this GitHub Release as Latest stable and update index.stable
	  --tag <tag>          Override GitHub Release tag (defaults to version in release-manifest.json)
	  --title <title>      Override GitHub Release title (defaults to "fancyss <version>")
	  --notes-file <file>  Custom Markdown file for GitHub Release body (default: auto-extract from Changelog.txt)
	  --dry-run            Validate packages and preview index/release actions without modifying index or calling gh
	  --skip-gh            Update packages/release-manifest.json & packages/release-index.json locally without calling gh
	EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--prerelease) CHANNEL="prerelease" ;;
	--stable) CHANNEL="stable" ;;
	--tag) shift; TAG_OVERRIDE="${1:-}" ;;
	--title) shift; TITLE_OVERRIDE="${1:-}" ;;
	--notes-file) shift; NOTES_FILE="${1:-}" ;;
	--dry-run) DRY_RUN=1 ;;
	--skip-gh) SKIP_GH=1 ;;
	-h|--help) usage; exit 0 ;;
	*) echo "Unknown option: $1" >&2; usage; exit 1 ;;
	esac
	shift
done

if [ -z "$CHANNEL" ]; then
	echo "ERROR: Please specify --prerelease or --stable." >&2
	usage
	exit 1
fi

if [ ! -f "$MANIFEST_FILE" ]; then
	echo "ERROR: $MANIFEST_FILE not found. Please run ./build.sh first." >&2
	exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Verify all 14 tarballs & update manifest + dual-channel release-index.json
python3 - "$REPO_ROOT" "$CHANNEL" "$TAG_OVERRIDE" "$DRY_RUN" "$TMP_DIR" "$REPO_SLUG" <<'PY'
import datetime, hashlib, json, re, subprocess, sys
from pathlib import Path

root = Path(sys.argv[1])
channel = sys.argv[2]
tag_override = sys.argv[3].strip()
dry_run = sys.argv[4] == "1"
tmp_dir = Path(sys.argv[5])
repo_slug = sys.argv[6]

pkg_dir = root / "packages"
manifest_path = pkg_dir / "release-manifest.json"
index_path = pkg_dir / "release-index.json"
legacy_path = pkg_dir / "version.json.js"
changelog_path = root / "Changelog.txt"

manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
version = str(manifest.get("version") or "").strip()
if not version:
    raise SystemExit("ERROR: manifest missing version")

tag = tag_override or str(manifest.get("tag") or version)
is_pre = (channel == "prerelease")
now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

expected_keys = [
    f"{arch}_{ed}"
    for arch in ("arm", "hnd", "hnd_v8", "qca", "mtk", "ipq32", "ipq64")
    for ed in ("full", "lite")
]
packages = manifest.get("packages") or {}
for key in expected_keys:
    fname = f"fancyss_{key}.tar.gz"
    fpath = pkg_dir / fname
    if not fpath.is_file():
        raise SystemExit(f"ERROR: missing package file {fpath}")
    blob = fpath.read_bytes()
    sha = hashlib.sha256(blob).hexdigest()
    md5 = hashlib.md5(blob).hexdigest()
    sz = len(blob)
    prev = packages.get(key) or {}
    if prev.get("sha256") and prev["sha256"] != sha:
        raise SystemExit(f"ERROR: sha256 mismatch for {fname} (disk != manifest)")
    packages[key] = {"file": fname, "sha256": sha, "md5": md5, "size": sz}

manifest["tag"] = tag
manifest["prerelease"] = is_pre
manifest["published_at"] = now_iso
manifest["packages"] = packages

def parse_semver(v):
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$", str(v or "").strip())
    if not m:
        return ((0, 0, 0), 1, ())
    core = (int(m.group(1)), int(m.group(2)), int(m.group(3)))
    if not m.group(4):
        return (core, 1, ())
    parts = tuple((0, int(p)) if p.isdigit() else (1, p) for p in m.group(4).split("."))
    return (core, 0, parts)

def build_index_entry(m):
    return {
        "version": m["version"],
        "tag": m["tag"],
        "prerelease": bool(m["prerelease"]),
        "published_at": m.get("published_at") or "",
        "notes": m.get("notes") or [],
        "packages": {
            k: {
                "file": v["file"],
                "sha256": v["sha256"],
                "size": int(v.get("size") or 0),
            }
            for k, v in (m.get("packages") or {}).items()
        },
    }

# Load or bootstrap existing release-index.json
if index_path.is_file():
    index_obj = json.loads(index_path.read_text(encoding="utf-8"))
else:
    index_obj = {
        "schema": 1,
        "name": "fancyss",
        "repo": repo_slug,
        "updated_at": now_iso,
        "stable": None,
        "prerelease": None,
    }
    if legacy_path.is_file():
        leg = json.loads(legacy_path.read_text(encoding="utf-8"))
        lver = str(leg.get("version") or "").strip()
        if lver and lver != version:
            # Try reading asset sizes from GitHub Release if gh is logged in
            gh_sizes = {}
            gh_pub = ""
            try:
                out = subprocess.check_output(
                    ["gh", "release", "view", lver, "--repo", repo_slug, "--json", "publishedAt,assets"],
                    stderr=subprocess.DEVNULL,
                    text=True,
                )
                meta = json.loads(out)
                gh_pub = meta.get("publishedAt") or ""
                for a in meta.get("assets") or []:
                    gh_sizes[a["name"]] = int(a.get("size") or 0)
            except Exception:
                pass
            lpkgs = {}
            for k in expected_keys:
                sha = leg.get(f"sha256_{k}")
                if sha:
                    fn = f"fancyss_{k}.tar.gz"
                    lpkgs[k] = {"file": fn, "sha256": sha, "size": gh_sizes.get(fn, 0)}
            index_obj["stable"] = {
                "version": lver,
                "tag": lver,
                "prerelease": False,
                "published_at": gh_pub,
                "notes": [],
                "packages": lpkgs,
            }

entry = build_index_entry(manifest)
index_obj["schema"] = 1
index_obj["name"] = "fancyss"
index_obj["repo"] = repo_slug
index_obj["updated_at"] = now_iso

if is_pre:
    index_obj["prerelease"] = entry
else:
    index_obj["stable"] = entry
    cur_pre = index_obj.get("prerelease")
    if isinstance(cur_pre, dict) and cur_pre.get("version"):
        if parse_semver(cur_pre["version"]) <= parse_semver(version):
            index_obj["prerelease"] = None

# Extract full Changelog section for GitHub Release body
body_lines = []
if changelog_path.is_file():
    in_sec = False
    for raw in changelog_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if re.match(rf"^{re.escape(version)}(?:[（(]|\s|$)", raw):
            in_sec = True
            body_lines.append(f"## fancyss {raw.strip()}")
            continue
        if in_sec and re.match(r"^[0-9]+\.[0-9]+\.[0-9]+", raw):
            break
        if in_sec:
            body_lines.append(raw)
(tmp_dir / "release_notes.md").write_text("\n".join(body_lines).strip() + "\n", encoding="utf-8")
(tmp_dir / "meta.env").write_text(f"VERSION={version}\nTAG={tag}\n", encoding="utf-8")

if dry_run:
    print(f"[DRY-RUN] Verified all 14 packages for {version} (tag={tag}, channel={channel})")
    print(f"[DRY-RUN] stable={index_obj.get('stable') and index_obj['stable'].get('version')} | prerelease={index_obj.get('prerelease') and index_obj['prerelease'].get('version')}")
else:
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    index_path.write_text(json.dumps(index_obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Updated {manifest_path.name} and {index_path.name} (version={version}, tag={tag}, channel={channel})")
PY

# shellcheck source=/dev/null
. "$TMP_DIR/meta.env"
TITLE="${TITLE_OVERRIDE:-fancyss $VERSION}"
BODY_FILE="${NOTES_FILE:-$TMP_DIR/release_notes.md}"

ASSETS=("$PKG_DIR"/fancyss_*.tar.gz "$MANIFEST_FILE" "$INDEX_FILE")

if [ "$DRY_RUN" = "1" ]; then
	echo "[DRY-RUN] Would publish GitHub Release:"
	echo "  repo:    $REPO_SLUG"
	echo "  tag:     $TAG"
	echo "  title:   $TITLE"
	echo "  channel: $CHANNEL"
	echo "  assets:  ${#ASSETS[@]} files (14 tar.gz + release-manifest.json + release-index.json)"
	exit 0
fi

if [ "$SKIP_GH" = "1" ]; then
	echo "Skipped gh release publish (--skip-gh)."
	echo "Next step: git add packages/release-index.json && git commit -m \"chore(release): update release-index.json for $VERSION\""
	exit 0
fi

if ! command -v gh >/dev/null 2>&1; then
	echo "ERROR: gh CLI not installed. Re-run with --skip-gh or install gh." >&2
	exit 1
fi

if gh release view "$TAG" --repo "$REPO_SLUG" >/dev/null 2>&1; then
	echo "Release $TAG already exists on $REPO_SLUG; uploading assets with --clobber..."
	gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO_SLUG" --clobber
	if [ "$CHANNEL" = "prerelease" ]; then
		gh release edit "$TAG" --repo "$REPO_SLUG" --title "$TITLE" --notes-file "$BODY_FILE" --prerelease
	else
		gh release edit "$TAG" --repo "$REPO_SLUG" --title "$TITLE" --notes-file "$BODY_FILE" --prerelease=false --latest
	fi
else
	if [ "$CHANNEL" = "prerelease" ]; then
		gh release create "$TAG" "${ASSETS[@]}" --repo "$REPO_SLUG" --title "$TITLE" --notes-file "$BODY_FILE" --prerelease
	else
		gh release create "$TAG" "${ASSETS[@]}" --repo "$REPO_SLUG" --title "$TITLE" --notes-file "$BODY_FILE" --latest
	fi
fi

echo ""
echo "GitHub Release published: https://github.com/$REPO_SLUG/releases/tag/$TAG"
echo "Reminder: commit ONLY the lightweight index (do NOT commit packages/*.tar.gz unless publishing a bridge release):"
echo "  git add packages/release-index.json && git commit -m \"chore(release): update release-index.json for $VERSION\""
