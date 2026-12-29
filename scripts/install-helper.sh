#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: Installing the MacChargePilot helper daemon requires root privileges (sudo)." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER_SOURCE="${1:-}"

if [[ -z "${HELPER_SOURCE}" ]]; then
    if [[ -x "${SCRIPT_DIR}/../MacOS/MacChargePilotHelper" ]]; then
        HELPER_SOURCE="${SCRIPT_DIR}/../MacOS/MacChargePilotHelper"
    elif [[ -x "${SCRIPT_DIR}/MacChargePilotHelper" ]]; then
        HELPER_SOURCE="${SCRIPT_DIR}/MacChargePilotHelper"
    fi
fi

if [[ -z "${HELPER_SOURCE}" || ! -x "${HELPER_SOURCE}" ]]; then
    echo "Error: Could not locate executable MacChargePilotHelper binary." >&2
    exit 1
fi

INSTALL_DIR="/Library/PrivilegedHelperTools"
TARGET_BIN="${INSTALL_DIR}/com.ygercan.macchargepilot.helper"
PLIST_PATH="/Library/LaunchDaemons/com.ygercan.macchargepilot.daemon.plist"
LABEL="com.ygercan.macchargepilot.daemon"
SOCKET_PATH="/var/run/macchargepilot.sock"

mkdir -p "${INSTALL_DIR}"
cp -f "${HELPER_SOURCE}" "${TARGET_BIN}"
chown root:wheel "${TARGET_BIN}"
chmod 755 "${TARGET_BIN}"

cat <<EOF > "${PLIST_PATH}"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${TARGET_BIN}</string>
        <string>daemon</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/var/log/macchargepilot_daemon.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/macchargepilot_daemon.err</string>
</dict>
</plist>
EOF

chown root:wheel "${PLIST_PATH}"
chmod 644 "${PLIST_PATH}"

launchctl bootout "system/${LABEL}" 2>/dev/null || launchctl unload "${PLIST_PATH}" 2>/dev/null || true
rm -f "${SOCKET_PATH}"
launchctl bootstrap system "${PLIST_PATH}" 2>/dev/null || launchctl load "${PLIST_PATH}"

for _ in 1 2 3 4 5; do
    if [[ -S "${SOCKET_PATH}" ]]; then
        echo "OK: ${SOCKET_PATH} is active."
        exit 0
    fi
    sleep 0.5
done

echo "Warning: ${SOCKET_PATH} did not appear within 2.5 seconds." >&2
exit 1
