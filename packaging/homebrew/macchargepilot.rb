cask "macchargepilot" do
  version "1.0.0"
  sha256 :no_check

  url "https://github.com/ygercan/MacChargePilot/releases/download/v#{version}/MacChargePilot-v#{version}.zip"
  name "MacChargePilot"
  desc "Native Apple Silicon menu bar utility for battery health, charge limiting, calibration, and live telemetry"
  homepage "https://github.com/ygercan/MacChargePilot"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sequoia
  depends_on arch: :arm64

  app "MacChargePilot.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:         ["-dr", "com.apple.quarantine", "{{appdir}}/MacChargePilot.app"],
        must_succeed: false
  end

  uninstall launchctl: "com.ygercan.macchargepilot.daemon",
            delete:    [
              "/Library/PrivilegedHelperTools/com.ygercan.macchargepilot.helper",
              "/Library/LaunchDaemons/com.ygercan.macchargepilot.daemon.plist",
              "/var/run/macchargepilot.sock",
            ]

  zap trash: [
    "~/Library/Preferences/com.ygercan.macchargepilot.plist",
    "~/Library/Application Support/MacChargePilot",
  ]
end
