# MacChargePilot

Native **Apple Silicon (`arm64`)** macOS menu bar utility for battery health, charge limiting, calibration, thermal protection, and live power telemetry. Built with SwiftPM, SwiftUI, and **Liquid Glass** (`macOS 26+` SDK with `macOS 15 Sequoia` fallback).

> **Zero telemetry.** Zero background network requests unless you explicitly opt in to weekly update checks. MIT licensed.

---

## Features

- **Hybrid Charge Engine (macOS 15 / 26 / 27)**
  - **SMC Direct Mode:** `CHTE` (macOS 26 Tahoe) and `CH0B`/`CH0C` (macOS 15 Sequoia) for true AC bypass and **20–100%** custom limits.
  - **Native PowerUI Mode (Zero Root):** Dynamically loads `PowerUI.framework` at runtime (`MCLFeatureState` aware) for **80–100%** native charge limiting without installing a daemon.
  - **Opt-In Adapter Mode:** Safe fallback using watchdog-guarded `CHIE` adapter control on firmware-gated macOS 26.7 / 27 systems.
- **Sailing Mode & Heat Protection:** Configurable hysteresis ranges (default 5% sailing band, 35°C thermal cutoff with 3°C cool-down hysteresis).
- **Top Up 100% & Forced / Automatic Discharge:** One-click temporary full charge and controlled discharging down to your limit or safety floor (minimum 10%).
- **Clamshell-Safe Design:** Blocks adapter-cut discharge by default when the lid is closed with an external display attached; acquires `IOPMAssertion` before cutting AC and holds a 3s stabilization window on reconnect.
- **5-Step Calibration Mode:** Deterministic state machine (`100% → floor → 100% → settle → limit`) that auto-suspends Sailing & Auto-Discharge, handles thermal pauses, and detects macOS forced calibration without locking the UI.
- **MagSafe 3 LED & Auto Low Power Mode:** Automatic LED sync (`ACLC`), sleep LED off option, instant kernel `pmset -b 1 -c 0` switch on unplug, plus optional battery-percentage LPM threshold.
- **Diagnostics, Thermals & Local History:** 3-node power flow (`Adapter → System PSTR + Battery`), insufficient-adapter alert, 3-cell SMC temperatures (`TB0T`, `TB1T`, `TB2T` + `Δ°C` spread), USB-PD adapter details, on-demand Top Energy Consumers with `Quit`, and local JSON + Swift Charts health history.
- **Floating Liquid Glass HUD Alerts:** Optional non-activating banners for low battery thresholds, accidental unplug, Heat Guard, insufficient adapter, and calibration reminders.
- **Zero-TCC Global Shortcuts:** Optional `Top Up 100%` and `Low Power Mode` shortcuts via Carbon `RegisterEventHotKey` (requires 2+ modifiers, zero Accessibility permission needed).

---

## Hardware & Firmware Compatibility

| Environment | Detected Backend | Capabilities |
|---|---|---|
| macOS 15 – 26.6 + Helper installed | `SMC Direct` | 20–100% limit, true AC Bypass, Sailing, Heat Guard, Top Up, Discharge, Calibration, MagSafe LED, Auto LPM |
| macOS 26.7 / 27 gated firmware + Helper | `Native + Adapter Mode` | Native 80–100% limit, optional watchdog-guarded sub-80% `CHIE` mode, Discharge, Calibration, MagSafe LED, Auto LPM |
| Zero Root (no Helper installed) | `Native PowerUI` | macOS 26.4+ 80–100% native limit, full telemetry, 3-cell thermals, USB-PD X-Ray, Swift Charts history, Alerts |

---

## Safety & Fail-Safe Recovery

1. **Application Lifecycle Hooks:** Immediately restores AC power (`CHIE = 0x00`) and releases sleep assertions on quit, `SIGINT`/`SIGTERM`, sleep, and power-off.
2. **Independent Daemon Watchdog:** While `CHIE` adapter cut is active, `MacChargePilotHelper` checks every 5 seconds and automatically restores `CHIE = 0x00` and `ACLC = 0x00` if the UI stops sending heartbeats for 30 seconds or the battery hits the configured safety floor.
3. **Peer-UID Socket Enforcement & Whitelist:** The helper socket verifies caller identity with `getpeereid` (allowing only `root` or the active console user) and strictly restricts SMC writes to `CH0B`, `CH0C`, `CHTE`, `CHIE`, and `ACLC`.

### Emergency CLI Reset

```bash
sudo /Library/PrivilegedHelperTools/com.ygercan.macchargepilot.helper reset
```

---

## Installation

### Homebrew (once published to `ygercan/homebrew-tap`)

```bash
brew tap ygercan/tap
brew install --cask ygercan/tap/macchargepilot
```

### Build from Source (Apple Silicon macOS 15+ / Xcode 26+ SDK)

```bash
swift test
./scripts/build.sh
open build/MacChargePilot.app
```

---

## Privacy

- Zero analytics, crash reporting, or telemetry.
- Local settings are stored in `~/Library/Preferences/com.ygercan.macchargepilot.plist`.
- Battery history is stored strictly locally in `~/Library/Application Support/MacChargePilot/history.json`.
- Update checks use a rate-limit-free `HEAD` redirect check against `https://github.com/ygercan/MacChargePilot/releases/latest` (manual, or opt-in weekly check off by default).

---

## License

MIT — © 2026 [ygercan](https://github.com/ygercan)
