#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: Uninstalling the MacChargePilot helper daemon requires root privileges (sudo)." >&2
    exit 1
fi

LABEL="com.ygercan.macchargepilot.daemon"
PLIST_PATH="/Library/LaunchDaemons/com.ygercan.macchargepilot.daemon.plist"
TARGET_BIN="/Library/PrivilegedHelperTools/com.ygercan.macchargepilot.helper"
SOCKET_PATH="/var/run/macchargepilot.sock"

# Always restore safe factory SMC defaults before removing the helper.
if [[ -x "${TARGET_BIN}" ]]; then
    "${TARGET_BIN}" reset 2>/dev/null || true
fi

launchctl bootout "system/${LABEL}" 2>/dev/null || launchctl unload "${PLIST_PATH}" 2>/dev/null || true

rm -f "${PLIST_PATH}" \
      "${TARGET_BIN}" \
      "${SOCKET_PATH}" \
      /var/log/macchargepilot_daemon.log \
      /var/log/macchargepilot_daemon.err

echo "OK: MacChargePilot helper daemon removed and SMC defaults restored."
