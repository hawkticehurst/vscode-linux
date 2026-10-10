#!/usr/bin/env bash

set -euo pipefail
shopt -s nullglob

if [ "$#" -ne 5 ]; then
  echo "Usage: $0 <stable|insiders> <archive-path> <archive-sha256> <version> <output-path>" >&2
  exit 1
fi

CHANNEL="$1"
ARCHIVE_PATH="$2"
ARCHIVE_SHA="$3"
VERSION="$4"
OUTPUT_PATH="$5"

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd)
APPIMAGETOOL_VERSION="1.9.1"
APPIMAGETOOL_SHA="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-x86_64.AppImage"
APPIMAGE_RUNTIME_VERSION="20251108"
APPIMAGE_RUNTIME_SHA="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"
APPIMAGE_RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/${APPIMAGE_RUNTIME_VERSION}/runtime-x86_64"
UPDATE_REPOSITORY_SLUG="${GITHUB_REPOSITORY:-hawkticehurst/vscode-linux}"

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
    APPIMAGE_CLASS="visual_studio_code"
    DESKTOP_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.desktop"
    URL_HANDLER_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code-url-handler.desktop"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/stable/com.visualstudio.code.metainfo.xml"
    PNG_GLOB="${REPO_ROOT}/assets/icons/vscode_*.png"
    SVG_SOURCE="${REPO_ROOT}/assets/icons/vscode.svg"
    UPDATE_RELEASE="latest"
    UPDATE_FILENAME="vscode-appimage-stable.AppImage.zsync"
    ;;
  insiders)
    APP_ID="com.visualstudio.code.insiders"
    EXECUTABLE="code-insiders"
    APPIMAGE_CLASS="visual_studio_code__insiders"
    DESKTOP_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.desktop"
    URL_HANDLER_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders-url-handler.desktop"
    METAINFO_SOURCE="${REPO_ROOT}/flatpak/insiders/com.visualstudio.code.insiders.metainfo.xml"
    PNG_GLOB="${REPO_ROOT}/assets/icons/vscode_insiders_*.png"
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
APPSTREAM_PATH="${APPDIR}/usr/share/metainfo/${APP_ID}.appdata.xml"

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

PACKAGE_JSON_PATH="${CONTENT_DIR}/resources/app/package.json"
DESKTOP_NAME_COUNT=$(grep -c '"desktopName"[[:space:]]*:' "${PACKAGE_JSON_PATH}" || true)
if [ "${DESKTOP_NAME_COUNT}" -ne 1 ]; then
  echo "Expected exactly one desktopName in ${PACKAGE_JSON_PATH}, found ${DESKTOP_NAME_COUNT}" >&2
  exit 1
fi
sed -i -E \
  "s|^([[:space:]]*)\"desktopName\"[[:space:]]*:[[:space:]]*\"[^\"]+\"(,?)[[:space:]]*$|\\1\"desktopName\": \"${APPIMAGE_CLASS}.desktop\"\\2|" \
  "${PACKAGE_JSON_PATH}"
if ! grep -Eq "\"desktopName\"[[:space:]]*:[[:space:]]*\"${APPIMAGE_CLASS}\\.desktop\"" "${PACKAGE_JSON_PATH}"; then
  echo "Failed to set desktopName in ${PACKAGE_JSON_PATH}" >&2
  exit 1
fi

cat > "${APPDIR}/AppRun" <<EOF
#!/bin/sh
set -eu
HERE=\${APPDIR:-\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd -P)}
exec "\${HERE}/usr/bin/${EXECUTABLE}" "\$@"
EOF
chmod +x "${APPDIR}/AppRun"

cat > "${APPDIR}/usr/bin/${EXECUTABLE}" <<EOF
#!/bin/sh
set -eu
HERE=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd -P)
exec "\${HERE}/../share/${EXECUTABLE}/${EXECUTABLE}" "\$@"
EOF
chmod +x "${APPDIR}/usr/bin/${EXECUTABLE}"

sed \
  -e "s|^Exec=${EXECUTABLE} |Exec=${EXECUTABLE} --class=${APPIMAGE_CLASS} |" \
  -e "s|^StartupWMClass=.*|StartupWMClass=${APPIMAGE_CLASS}|" \
  "${DESKTOP_SOURCE}" \
  > "${APPDIR}/usr/share/applications/${APP_ID}.desktop"
sed \
  "s|^Exec=${EXECUTABLE} |Exec=${EXECUTABLE} --class=${APPIMAGE_CLASS} |" \
  "${URL_HANDLER_SOURCE}" \
  > "${APPDIR}/usr/share/applications/$(basename "${URL_HANDLER_SOURCE}")"
install -Dm644 "${METAINFO_SOURCE}" "${APPSTREAM_PATH}"
install -Dm644 \
  "${REPO_ROOT}/flatpak/shared/com.visualstudio.code-workspace.xml" \
  "${APPDIR}/usr/share/mime/packages/com.visualstudio.code-workspace.xml"

for icon_path in ${PNG_GLOB}; do
  icon_name=$(basename "${icon_path}")
  icon_size=$(printf '%s' "${icon_name}" | sed -E 's/.*_([0-9]+)\.png/\1/')
  if [ -z "${icon_size}" ] || [ "${icon_size}" = "${icon_name}" ]; then
    continue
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
chmod +x "${APPIMAGETOOL_PATH}"

curl --fail --location --retry 3 --show-error \
  --output "${APPIMAGE_RUNTIME_PATH}" \
  "${APPIMAGE_RUNTIME_URL}"
printf '%s  %s\n' "${APPIMAGE_RUNTIME_SHA}" "${APPIMAGE_RUNTIME_PATH}" | sha256sum --check -

mkdir -p "$(dirname "${OUTPUT_PATH}")"
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 VERSION="${VERSION}" \
  "${APPIMAGETOOL_PATH}" \
  --no-appstream \
  --runtime-file "${APPIMAGE_RUNTIME_PATH}" \
  --updateinformation "${UPDATE_INFORMATION}" \
  "${APPDIR}" \
  "${OUTPUT_PATH}"

zsyncmake \
  -u "${UPDATE_FILENAME%.zsync}" \
  -o "${OUTPUT_PATH}.zsync" \
  "${OUTPUT_PATH}"

if [ ! -s "${OUTPUT_PATH}.zsync" ]; then
  echo "zsyncmake did not generate update metadata: ${OUTPUT_PATH}.zsync" >&2
  exit 1
fi

APPIMAGE_PATH=$(realpath "${OUTPUT_PATH}")
EMBEDDED_UPDATE_INFORMATION=$("${APPIMAGE_PATH}" --appimage-updateinformation)
if [ "${EMBEDDED_UPDATE_INFORMATION}" != "${UPDATE_INFORMATION}" ]; then
  echo "Unexpected embedded update information: ${EMBEDDED_UPDATE_INFORMATION}" >&2
  exit 1
fi
