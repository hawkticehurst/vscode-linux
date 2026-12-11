#!/usr/bin/env bash

set -euo pipefail

if [ "$#" -lt 4 ] || [ "$#" -gt 6 ]; then
  echo "Usage: $0 <stable|insiders> <resolved-archive-url> <sha256> <output-path> [version] [build-date]" >&2
  exit 1
fi

CHANNEL="$1"
ARCHIVE_URL="$2"
ARCHIVE_SHA="$3"
OUTPUT_PATH="$4"
VERSION="${5:-}"
BUILD_DATE="${6:-}"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd)
FLATHUB_REPO_URL="https://flathub.org/repo/flathub.flatpakrepo"

case "${CHANNEL}" in
  stable)
    MANIFEST_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.yaml"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.metainfo.xml"
    APP_ID="com.visualstudio.code"
    ;;
  insiders)
    MANIFEST_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.yaml"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.metainfo.xml"
    APP_ID="com.visualstudio.code.insiders"
    ;;
  *)
    echo "Unsupported channel: ${CHANNEL}" >&2
    exit 1
    ;;
esac

if [[ ! "${ARCHIVE_URL}" =~ ^https:// ]]; then
  echo "Invalid archive URL (expected https://): ${ARCHIVE_URL}" >&2
  exit 1
fi

if [[ ! "${ARCHIVE_SHA}" =~ ^[[:xdigit:]]{64}$ ]]; then
  echo "Invalid SHA-256 checksum: ${ARCHIVE_SHA}" >&2
  exit 1
fi

if command -v flatpak-builder >/dev/null 2>&1; then
  FLATPAK_BUILDER_CMD=(flatpak-builder)
elif command -v flatpak >/dev/null 2>&1 && flatpak info org.flatpak.Builder >/dev/null 2>&1; then
  FLATPAK_BUILDER_CMD=(flatpak run org.flatpak.Builder)
else
  echo "flatpak-builder is required (install your distro's flatpak-builder package or org.flatpak.Builder from Flathub)" >&2
  exit 1
fi

WORKDIR=$(mktemp -d)
cleanup() {
  rm -rf "${WORKDIR}"
}
trap cleanup EXIT

MANIFEST_DIR=$(dirname "${MANIFEST_SOURCE}")
MANIFEST_PATH="${WORKDIR}/${APP_ID}.yaml"
METAINFO_PATH="${WORKDIR}/${APP_ID}.metainfo.xml"
BUILD_DIR="${WORKDIR}/build-dir"
REPO_DIR="${WORKDIR}/repo"
STATE_DIR="${FLATPAK_BUILDER_STATE_DIR:-${WORKDIR}/.flatpak-builder}"

cp "${METAINFO_SOURCE}" "${METAINFO_PATH}"

if [ -n "${VERSION}" ]; then
  python3 - "${METAINFO_PATH}" "${VERSION}" "${BUILD_DATE}" "${CHANNEL}" <<'PY'
import datetime
import re
import sys
import xml.etree.ElementTree as ET

metainfo_path, version, raw_date, channel = sys.argv[1:5]
if raw_date:
    date_str = raw_date[:10]
else:
    date_str = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")

tree = ET.parse(metainfo_path)
root = tree.getroot()
releases = root.find("releases")
if releases is None:
    releases = ET.SubElement(root, "releases")

existing_versions = {rel.attrib.get("version") for rel in releases.findall("release")}
if version not in existing_versions:
    rel = ET.Element("release", {"version": version, "date": date_str})
    m = re.match(r"^(\d+)\.(\d+)", version)
    if m and channel == "stable":
        url_el = ET.SubElement(rel, "url", {"type": "details"})
        url_el.text = f"https://code.visualstudio.com/updates/v{m.group(1)}_{m.group(2)}"
    releases.insert(0, rel)

ET.indent(tree, space="  ")
tree.write(metainfo_path, encoding="UTF-8", xml_declaration=True)
with open(metainfo_path, "a", encoding="utf-8") as fh:
    fh.write("\n")
PY
fi

if command -v appstreamcli >/dev/null 2>&1; then
  appstreamcli validate --no-net "${METAINFO_PATH}"
fi

# Resolve placeholders and relative file paths into an isolated manifest inside WORKDIR
# so no temporary files are ever left inside the git working tree.
python3 - "${MANIFEST_SOURCE}" "${MANIFEST_PATH}" "${MANIFEST_DIR}" "${ARCHIVE_URL}" "${ARCHIVE_SHA}" "${METAINFO_PATH}" "${APP_ID}" <<'PY'
import os
import re
import sys

src_path, dst_path, manifest_dir, archive_url, archive_sha, metainfo_path, app_id = sys.argv[1:8]
metainfo_name = f"{app_id}.metainfo.xml"

with open(src_path, "r", encoding="utf-8") as fh:
    lines = fh.readlines()

url_replaced = 0
sha_replaced = 0
out_lines = []

for line in lines:
    if re.match(r"^\s*url:\s*PLACEHOLDER_URL\s*$", line):
        indent = line[: len(line) - len(line.lstrip())]
        out_lines.append(f"{indent}url: {archive_url}\n")
        url_replaced += 1
        continue
    if re.match(r"^\s*sha256:\s*PLACEHOLDER\s*$", line):
        indent = line[: len(line) - len(line.lstrip())]
        out_lines.append(f"{indent}sha256: {archive_sha}\n")
        sha_replaced += 1
        continue

    m = re.match(r"^(\s*path:\s*)(\S+)(\s*)$", line)
    if m:
        prefix, rel_path, suffix = m.groups()
        if rel_path == metainfo_name:
            resolved = os.path.abspath(metainfo_path)
        elif not os.path.isabs(rel_path):
            resolved = os.path.abspath(os.path.join(manifest_dir, rel_path))
        else:
            resolved = rel_path
        out_lines.append(f"{prefix}{resolved}\n")
        continue

    out_lines.append(line)

if url_replaced != 1 or sha_replaced != 1:
    raise SystemExit(
        f"Expected exactly 1 URL and 1 SHA placeholder in {src_path}, "
        f"replaced url={url_replaced}, sha={sha_replaced}"
    )

with open(dst_path, "w", encoding="utf-8") as fh:
    fh.writelines(out_lines)
PY

mkdir -p "$(dirname "${OUTPUT_PATH}")" "${STATE_DIR}"
"${FLATPAK_BUILDER_CMD[@]}" \
  --force-clean \
  --ccache \
  --state-dir="${STATE_DIR}" \
  --repo="${REPO_DIR}" \
  "${BUILD_DIR}" \
  "${MANIFEST_PATH}"

flatpak build-bundle \
  --runtime-repo="${FLATHUB_REPO_URL}" \
  "${REPO_DIR}" \
  "${OUTPUT_PATH}" \
  "${APP_ID}"
