#!/usr/bin/env bash

set -euo pipefail

if [ "$#" -ne 4 ]; then
  echo "Usage: $0 <stable|insiders> <tag-prefix> <output-file> <event-name>" >&2
  exit 1
fi

CHANNEL="$1"
TAG_PREFIX="$2"
OUTPUT_FILE="$3"
EVENT_NAME="$4"

case "$CHANNEL" in
  stable)
    DOWNLOAD_CHANNEL="stable"
    ARCHIVE_PATH="/tmp/vscode-stable.tar.gz"
    ;;
  insiders)
    DOWNLOAD_CHANNEL="insider"
    ARCHIVE_PATH="/tmp/vscode-insiders.tar.gz"
    ;;
  *)
    echo "Unsupported channel: $CHANNEL" >&2
    exit 1
    ;;
esac

METADATA_URL="https://update.code.visualstudio.com/api/update/linux-x64/${DOWNLOAD_CHANNEL}/latest"
METADATA_JSON=$(curl --fail --silent --show-error --location --retry 3 "${METADATA_URL}")

mapfile -t METADATA_FIELDS < <(
  python3 -c '
import datetime
import json
import re
import sys

data = json.loads(sys.stdin.read())
url = str(data.get("url") or "").strip()
sha = str(data.get("sha256hash") or "").strip().lower()
version = str(data.get("productVersion") or data.get("name") or "").strip()
commit = str(data.get("version") or "").strip()
raw_ts = data.get("timestamp")

if not url.startswith("https://"):
    raise SystemExit(f"Invalid upstream URL in metadata: {url!r}")
if not re.fullmatch(r"[0-9a-f]{64}", sha):
    raise SystemExit(f"Invalid upstream sha256hash in metadata: {sha!r}")
if not version:
    raise SystemExit("Missing VS Code version in upstream metadata")
if not re.fullmatch(r"[0-9a-fA-F]{7,40}", commit):
    raise SystemExit(f"Invalid upstream commit in metadata: {commit!r}")
if not isinstance(raw_ts, (int, float)) or raw_ts <= 0:
    raise SystemExit(f"Invalid upstream timestamp in metadata: {raw_ts!r}")

ts_seconds = raw_ts / 1000.0 if raw_ts >= 1_000_000_000_000 else float(raw_ts)
dt = datetime.datetime.fromtimestamp(ts_seconds, tz=datetime.timezone.utc)
build_timestamp = dt.strftime("%Y%m%d%H%M%S")
build_date = dt.strftime("%Y-%m-%dT%H:%M:%SZ")

fields = [url, sha, version, commit, build_timestamp, build_date]
for field in fields:
    if "\n" in field or "\r" in field:
        raise SystemExit(f"Unexpected newline in metadata field: {field!r}")
    print(field)
' <<< "${METADATA_JSON}"
)

if [ "${#METADATA_FIELDS[@]}" -ne 6 ]; then
  echo "Error: failed to parse upstream release metadata from ${METADATA_URL}" >&2
  exit 1
fi

CDN_URL="${METADATA_FIELDS[0]}"
SHA="${METADATA_FIELDS[1]}"
VERSION="${METADATA_FIELDS[2]}"
COMMIT="${METADATA_FIELDS[3]}"
BUILD_TIMESTAMP="${METADATA_FIELDS[4]}"
BUILD_DATE="${METADATA_FIELDS[5]}"

echo "Resolved CDN URL: ${CDN_URL}"

TAG="${TAG_PREFIX}-${SHA:0:12}"

if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  BUILD_NEEDED=false
else
  BUILD_NEEDED=true
fi

if [ "${EVENT_NAME}" = "workflow_dispatch" ]; then
  SHOULD_BUILD=true
else
  SHOULD_BUILD="${BUILD_NEEDED}"
fi

if [ "${SHOULD_BUILD}" = "true" ]; then
  curl --fail --location --retry 3 --show-error --output "${ARCHIVE_PATH}" "${CDN_URL}"
  if [ ! -s "${ARCHIVE_PATH}" ]; then
    echo "Error: download failed or archive is empty" >&2
    exit 1
  fi

  DOWNLOADED_SHA=$(sha256sum "${ARCHIVE_PATH}" | awk '{print $1}')
  if [ "${DOWNLOADED_SHA}" != "${SHA}" ]; then
    echo "Error: downloaded archive checksum (${DOWNLOADED_SHA}) does not match upstream metadata (${SHA})" >&2
    exit 1
  fi
fi

{
  echo "sha=${SHA}"
  echo "commit=${COMMIT}"
  echo "commit_short=${COMMIT:0:7}"
  echo "version=${VERSION}"
  echo "build_timestamp=${BUILD_TIMESTAMP}"
  echo "build_date=${BUILD_DATE}"
  echo "url=${CDN_URL}"
  echo "archive_path=${ARCHIVE_PATH}"
  echo "tag=${TAG}"
  echo "build_needed=${BUILD_NEEDED}"
  echo "should_build=${SHOULD_BUILD}"
} >> "${OUTPUT_FILE}"

echo "Upstream checksum: ${SHA}"
echo "Upstream commit: ${COMMIT}"
echo "Upstream build date: ${BUILD_DATE}"
echo "Detected VS Code version: ${VERSION}"
echo "Build needed (new upstream): ${BUILD_NEEDED}"
echo "Should build in this run: ${SHOULD_BUILD}"
