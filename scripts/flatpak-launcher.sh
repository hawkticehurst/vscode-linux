#!/bin/bash
# Shared launcher script for VS Code Stable and Insiders Flatpaks.
# Uses zypak-wrapper from Electron BaseApp to properly handle Electron sandboxing.

set -euo pipefail
shopt -s nullglob

BIN_NAME=$(basename -- "$0")
case "${BIN_NAME}" in
  code-insiders)
    APP_ID="com.visualstudio.code.insiders"
    LOG_PREFIX="flatpak-vscode-insiders"
    EXECUTABLE="code-insiders"
    EXTENSIONS_SUBDIR="vscode-insiders/extensions"
    ;;
  *)
    APP_ID="com.visualstudio.code"
    LOG_PREFIX="flatpak-vscode"
    EXECUTABLE="code"
    EXTENSIONS_SUBDIR="vscode/extensions"
    ;;
esac

function msg() {
  echo "${LOG_PREFIX}: $*" >&2
}

XDG_DATA_HOME="${XDG_DATA_HOME:-${HOME}/.local/share}"

# Discover Python site-packages path for tool extensions
PYTHON_SITEDIR=$(python3 <<'EOFPYTHON'
import os
import site
print(os.path.relpath(site.getusersitepackages(), site.getuserbase()))
EOFPYTHON
)

# Add tool extensions to PATH and PYTHONPATH
for tool_dir in /app/tools/*; do
  tool_bindir="${tool_dir}/bin"
  if [ -d "${tool_bindir}" ]; then
    msg "Adding ${tool_bindir} to PATH"
    export PATH="${PATH}:${tool_bindir}"
  fi
  tool_pythondir="${tool_dir}/${PYTHON_SITEDIR}"
  if [ -d "${tool_pythondir}" ]; then
    msg "Adding ${tool_pythondir} to PYTHONPATH"
    if [ -z "${PYTHONPATH:-}" ]; then
      export PYTHONPATH="${tool_pythondir}"
    else
      export PYTHONPATH="${PYTHONPATH}:${tool_pythondir}"
    fi
  fi
done

# Enable SDK extensions (e.g. FLATPAK_ENABLE_SDK_EXT=dotnet,golang)
SDK=()
if [ "${FLATPAK_ENABLE_SDK_EXT:-}" = "*" ]; then
  for d in /usr/lib/sdk/*; do
    SDK+=("${d##*/}")
  done
elif [ -n "${FLATPAK_ENABLE_SDK_EXT:-}" ]; then
  IFS=',' read -ra RAW_SDK <<< "${FLATPAK_ENABLE_SDK_EXT}"
  for entry in "${RAW_SDK[@]}"; do
    # Trim surrounding whitespace
    entry="${entry#"${entry%%[![:space:]]*}"}"
    entry="${entry%"${entry##*[![:space:]]}"}"
    if [ -n "${entry}" ]; then
      SDK+=("${entry}")
    fi
  done
fi

for i in "${SDK[@]}"; do
  if [[ -d "/usr/lib/sdk/${i}" ]]; then
    msg "Enabling SDK extension \"${i}\""
    if [[ -f "/usr/lib/sdk/${i}/enable.sh" ]]; then
      # shellcheck disable=SC1090
      . "/usr/lib/sdk/${i}/enable.sh"
    else
      export PATH="${PATH}:/usr/lib/sdk/${i}/bin"
    fi
  else
    msg "Requested SDK extension \"${i}\" is not installed"
  fi
done

# Provide /etc/shells from host if not present (or if dangling symlink) in sandbox
if [ ! -e /etc/shells ] && [ -e /var/run/host/etc/shells ]; then
  ln -sf /var/run/host/etc/shells /etc/shells
fi

exec env \
  CHROME_DESKTOP="${APP_ID}.desktop" \
  ELECTRON_RUN_AS_NODE=1 \
  PATH="${PATH}:${XDG_DATA_HOME}/node_modules/bin" \
  /app/bin/zypak-wrapper.sh "/app/vscode/${EXECUTABLE}" /app/vscode/resources/app/out/cli.js \
  --extensions-dir="${XDG_DATA_HOME}/${EXTENSIONS_SUBDIR}" \
  "$@"
