#!/usr/bin/env bash

set -euo pipefail
shopt -s nullglob

if [ "$#" -lt 5 ] || [ "$#" -gt 6 ]; then
  echo "Usage: $0 <stable|insiders> <archive-path> <archive-sha256> <version> <output-path> [build-date]" >&2
  exit 1
fi

CHANNEL="$1"
ARCHIVE_PATH="$2"
ARCHIVE_SHA="$3"
VERSION="$4"
OUTPUT_PATH="$5"
BUILD_DATE="${6:-}"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd)
APPIMAGETOOL_VERSION="1.9.1"
APPIMAGETOOL_SHA="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-x86_64.AppImage"
APPIMAGE_RUNTIME_VERSION="20251108"
APPIMAGE_RUNTIME_SHA="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"
APPIMAGE_RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/${APPIMAGE_RUNTIME_VERSION}/runtime-x86_64"
UPDATE_REPOSITORY_SLUG="${GITHUB_REPOSITORY:-hawkticehurst/vscode-linux}"
ICON_SIZES=(64 128 256 512)

if [[ ! "${UPDATE_REPOSITORY_SLUG}" =~ ^[^/]+/[^/]+$ ]]; then
  echo "Invalid GitHub repository slug: ${UPDATE_REPOSITORY_SLUG}" >&2
  exit 1
fi

UPDATE_OWNER="${UPDATE_REPOSITORY_SLUG%%/*}"
UPDATE_REPOSITORY="${UPDATE_REPOSITORY_SLUG#*/}"

case "${CHANNEL}" in
  stable)
    APP_ID="com.visualstudio.code"
    EXECUTABLE="code"
    URL_SCHEME="vscode"
    APPIMAGE_CLASS="visual_studio_code"
    DESKTOP_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.desktop"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.metainfo.xml"
    ICON_PREFIX="vscode"
    SVG_SOURCE="${REPO_ROOT}/assets/icons/vscode.svg"
    UPDATE_RELEASE="latest"
    UPDATE_FILENAME="vscode-appimage-stable.AppImage.zsync"
    ;;
  insiders)
    APP_ID="com.visualstudio.code.insiders"
    EXECUTABLE="code-insiders"
    URL_SCHEME="vscode-insiders"
    APPIMAGE_CLASS="visual_studio_code__insiders"
    DESKTOP_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.desktop"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.metainfo.xml"
    ICON_PREFIX="vscode_insiders"
    SVG_SOURCE="${REPO_ROOT}/assets/icons/vscode_insiders.svg"
    UPDATE_RELEASE="latest-pre"
    UPDATE_FILENAME="vscode-appimage-insiders.AppImage.zsync"
    ;;
  *)
    echo "Unsupported channel: ${CHANNEL}" >&2
    exit 1
    ;;
esac

UPDATE_INFORMATION="gh-releases-zsync|${UPDATE_OWNER}|${UPDATE_REPOSITORY}|${UPDATE_RELEASE}|${UPDATE_FILENAME}"

if [ ! -f "${ARCHIVE_PATH}" ]; then
  echo "VS Code archive does not exist: ${ARCHIVE_PATH}" >&2
  exit 1
fi

if [[ ! "${ARCHIVE_SHA}" =~ ^[[:xdigit:]]{64}$ ]]; then
  echo "Invalid SHA-256 checksum: ${ARCHIVE_SHA}" >&2
  exit 1
fi

if ! command -v zsyncmake >/dev/null 2>&1; then
  echo "zsyncmake is required to generate AppImage update metadata" >&2
  exit 1
fi

printf '%s  %s\n' "${ARCHIVE_SHA}" "${ARCHIVE_PATH}" | sha256sum --check -

WORKDIR=$(mktemp -d)
cleanup() {
  rm -rf "${WORKDIR}"
}
trap cleanup EXIT

APPDIR="${WORKDIR}/${APP_ID}.AppDir"
CONTENT_DIR="${APPDIR}/usr/share/${EXECUTABLE}"
APPIMAGETOOL_PATH="${WORKDIR}/appimagetool.AppImage"
APPIMAGE_RUNTIME_PATH="${WORKDIR}/runtime-x86_64"
APPSTREAM_PATH="${APPDIR}/usr/share/metainfo/${APP_ID}.metainfo.xml"

mkdir -p "${WORKDIR}/src"
tar --extract --gzip --no-same-owner --file="${ARCHIVE_PATH}" --directory="${WORKDIR}/src"

mapfile -t SOURCE_DIRS < <(find "${WORKDIR}/src" -mindepth 1 -maxdepth 1 -type d -print)
if [ "${#SOURCE_DIRS[@]}" -ne 1 ]; then
  echo "Expected exactly one directory in the VS Code archive, found ${#SOURCE_DIRS[@]}" >&2
  exit 1
fi
SOURCE_DIR="${SOURCE_DIRS[0]}"

if [ ! -x "${SOURCE_DIR}/${EXECUTABLE}" ]; then
  echo "VS Code executable is missing or not executable: ${SOURCE_DIR}/${EXECUTABLE}" >&2
  exit 1
fi

mkdir -p \
  "${CONTENT_DIR}" \
  "${APPDIR}/usr/bin" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/metainfo" \
  "${APPDIR}/usr/share/mime/packages"

cp -a "${SOURCE_DIR}/." "${CONTENT_DIR}/"

# Strip setuid bit from chrome-sandbox; FUSE mounts nosuid so SUID cannot work in an AppImage.
if [ -f "${CONTENT_DIR}/chrome-sandbox" ]; then
  chmod 0755 "${CONTENT_DIR}/chrome-sandbox"
fi

# Patch desktopName for Wayland/X11 desktop matching and disable upstream tarball update prompts.
python3 - "${CONTENT_DIR}/resources/app/package.json" "${CONTENT_DIR}/resources/app/product.json" "${APPIMAGE_CLASS}.desktop" <<'PY'
import json
import sys

pkg_path, prod_path, desktop_name = sys.argv[1:4]

with open(pkg_path, "r", encoding="utf-8") as fh:
    pkg = json.load(fh)
pkg["desktopName"] = desktop_name
with open(pkg_path, "w", encoding="utf-8") as fh:
    json.dump(pkg, fh, indent=2)
    fh.write("\n")

with open(prod_path, "r", encoding="utf-8") as fh:
    prod = json.load(fh)
prod.pop("updateUrl", None)
with open(prod_path, "w", encoding="utf-8") as fh:
    json.dump(prod, fh, indent=2)
    fh.write("\n")
PY

cat > "${APPDIR}/AppRun" <<EOF
#!/bin/sh
set -eu
HERE=\${APPDIR:-\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd -P)}
export PATH="\${HERE}/usr/bin:\${PATH}"
exec "\${HERE}/usr/bin/${EXECUTABLE}" "\$@"
EOF
chmod 0755 "${APPDIR}/AppRun"

cat > "${APPDIR}/usr/bin/${EXECUTABLE}" <<EOF
#!/bin/sh
set -eu
HERE=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd -P)
VSCODE_ROOT="\${HERE}/../share/${EXECUTABLE}"
ELECTRON="\${VSCODE_ROOT}/${EXECUTABLE}"
CLI="\${VSCODE_ROOT}/resources/app/out/cli.js"

# Forward to remote CLI when invoked inside a VS Code remote terminal
if [ -n "\${VSCODE_IPC_HOOK_CLI:-}" ]; then
  REMOTE_CLI=\$(which -a '${EXECUTABLE}' 2>/dev/null | grep '/remote-cli/' | head -n 1 || true)
  if [ -n "\${REMOTE_CLI}" ] && [ -x "\${REMOTE_CLI}" ]; then
    exec "\${REMOTE_CLI}" "\$@"
  fi
fi

USE_CLI=0
HAS_OPEN_URL=0
HAS_URL_ARG=0
HAS_CLASS=0

for arg in "\$@"; do
  case "\${arg}" in
    -h|--help|-v|--version|-s|--status|-w|--wait|--telemetry|tunnel|serve-web|chat|-)
      USE_CLI=1
      ;;
    --list-extensions|--update-extensions|--install-extension|--install-extension=*|--uninstall-extension|--uninstall-extension=*|--locate-shell-integration-path|--locate-shell-integration-path=*)
      USE_CLI=1
      ;;
    --open-url)
      HAS_OPEN_URL=1
      ;;
    --class|--class=*)
      HAS_CLASS=1
      ;;
    ${URL_SCHEME}://*)
      HAS_URL_ARG=1
      ;;
  esac
done

if [ "\${USE_CLI}" -eq 1 ]; then
  exec env ELECTRON_RUN_AS_NODE=1 "\${ELECTRON}" "\${CLI}" "\$@"
fi

if [ "\${HAS_URL_ARG}" -eq 1 ] && [ "\${HAS_OPEN_URL}" -eq 0 ]; then
  set -- --open-url "\$@"
fi

if [ "\${HAS_CLASS}" -eq 0 ]; then
  set -- --class="${APPIMAGE_CLASS}" "\$@"
fi

unset ELECTRON_RUN_AS_NODE
exec "\${ELECTRON}" "\$@"
EOF
chmod 0755 "${APPDIR}/usr/bin/${EXECUTABLE}"

# Generate the single AppImage desktop entry with %U, URL scheme MIME type, and StartupWMClass.
python3 - "${DESKTOP_SOURCE}" "${APPDIR}/usr/share/applications/${APP_ID}.desktop" "${EXECUTABLE}" "${APPIMAGE_CLASS}" "${URL_SCHEME}" <<'PY'
import sys

src_path, dst_path, executable, appimage_class, url_scheme = sys.argv[1:6]
scheme_mime = f"x-scheme-handler/{url_scheme};"

with open(src_path, "r", encoding="utf-8") as fh:
    lines = fh.readlines()

out_lines = []
for line in lines:
    if line.startswith(f"Exec={executable} "):
        updated = line.replace(f"Exec={executable} ", f"Exec={executable} --class={appimage_class} ", 1)
        if "%F" in updated and "--new-window" not in updated:
            updated = updated.replace("%F", "%U")
        out_lines.append(updated)
    elif line.startswith("StartupWMClass="):
        out_lines.append(f"StartupWMClass={appimage_class}\n")
    elif line.startswith("MimeType="):
        stripped = line.rstrip("\n")
        if not stripped.endswith(";"):
            stripped += ";"
        if scheme_mime not in stripped:
            stripped += scheme_mime
        out_lines.append(f"{stripped}\n")
    else:
        out_lines.append(line)

with open(dst_path, "w", encoding="utf-8") as fh:
    fh.writelines(out_lines)
PY

install -Dm644 "${METAINFO_SOURCE}" "${APPSTREAM_PATH}"

if [ -n "${VERSION}" ] && [ "${VERSION}" != "local" ]; then
  python3 - "${APPSTREAM_PATH}" "${VERSION}" "${BUILD_DATE}" "${CHANNEL}" <<'PY'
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

install -Dm644 \
  "${REPO_ROOT}/flatpak/shared/com.visualstudio.code-workspace.xml" \
  "${APPDIR}/usr/share/mime/packages/${APP_ID}-workspace.xml"

for icon_size in "${ICON_SIZES[@]}"; do
  icon_path="${REPO_ROOT}/assets/icons/${ICON_PREFIX}_${icon_size}.png"
  if [ ! -f "${icon_path}" ]; then
    echo "Missing icon asset: ${icon_path}" >&2
    exit 1
  fi

  install -Dm644 \
    "${icon_path}" \
    "${APPDIR}/usr/share/icons/hicolor/${icon_size}x${icon_size}/apps/${APP_ID}.png"
done

install -Dm644 \
  "${SVG_SOURCE}" \
  "${APPDIR}/usr/share/icons/hicolor/scalable/apps/${APP_ID}.svg"

ln -s "usr/share/applications/${APP_ID}.desktop" "${APPDIR}/${APP_ID}.desktop"
ln -s "usr/share/icons/hicolor/512x512/apps/${APP_ID}.png" "${APPDIR}/${APP_ID}.png"
ln -s "${APP_ID}.png" "${APPDIR}/.DirIcon"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "${APPDIR}/usr/share/applications/"*.desktop
fi

if command -v appstreamcli >/dev/null 2>&1; then
  appstreamcli validate --no-net "${APPSTREAM_PATH}"
fi

curl --fail --location --retry 3 --show-error \
  --output "${APPIMAGETOOL_PATH}" \
  "${APPIMAGETOOL_URL}"
printf '%s  %s\n' "${APPIMAGETOOL_SHA}" "${APPIMAGETOOL_PATH}" | sha256sum --check -
chmod 0755 "${APPIMAGETOOL_PATH}"

curl --fail --location --retry 3 --show-error \
  --output "${APPIMAGE_RUNTIME_PATH}" \
  "${APPIMAGE_RUNTIME_URL}"
printf '%s  %s\n' "${APPIMAGE_RUNTIME_SHA}" "${APPIMAGE_RUNTIME_PATH}" | sha256sum --check -

mkdir -p "$(dirname "${OUTPUT_PATH}")"
OUTPUT_ABS=$(realpath -m "${OUTPUT_PATH}")

# Run appimagetool from WORKDIR so any implicit .zsync output stays inside WORKDIR
# instead of polluting the caller's working directory.
(
  cd "${WORKDIR}" || exit 1
  APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 VERSION="${VERSION}" \
    "${APPIMAGETOOL_PATH}" \
    --no-appstream \
    --runtime-file "${APPIMAGE_RUNTIME_PATH}" \
    --updateinformation "${UPDATE_INFORMATION}" \
    "${APPDIR}" \
    "${OUTPUT_ABS}"
)

zsyncmake \
  -u "${UPDATE_FILENAME%.zsync}" \
  -o "${OUTPUT_ABS}.zsync" \
  "${OUTPUT_ABS}"

if [ ! -s "${OUTPUT_ABS}.zsync" ]; then
  echo "zsyncmake did not generate update metadata: ${OUTPUT_ABS}.zsync" >&2
  exit 1
fi

EMBEDDED_UPDATE_INFORMATION=$("${OUTPUT_ABS}" --appimage-updateinformation)
if [ "${EMBEDDED_UPDATE_INFORMATION}" != "${UPDATE_INFORMATION}" ]; then
  echo "Unexpected embedded update information: ${EMBEDDED_UPDATE_INFORMATION}" >&2
  exit 1
fi
