#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCES_DIR="$ROOT_DIR/Sources"
BIN_PATH="$ROOT_DIR/build/PortScope.app/Contents/MacOS/PortScope"

PASS=0
FAIL=0

check_absent() {
    local label="$1"
    local pattern="$2"
    if grep -rnE "$pattern" "$SOURCES_DIR" >/dev/null 2>&1; then
        echo "[FAIL] $label"
        grep -rnE "$pattern" "$SOURCES_DIR" || true
        FAIL=$((FAIL + 1))
    else
        echo "[PASS] $label"
        PASS=$((PASS + 1))
    fi
}

check_present() {
    local label="$1"
    local pattern="$2"
    local target="$3"
    if grep -rnE "$pattern" "$target" >/dev/null 2>&1; then
        echo "[PASS] $label"
        PASS=$((PASS + 1))
    else
        echo "[FAIL] $label"
        FAIL=$((FAIL + 1))
    fi
}

echo "=== PortScope Compliance & Security Audit ==="

# 1. Zero networking APIs
check_absent "No URLSession / Network.framework / NWConnection / socket APIs" \
    '\b(URLSession|import Network|NWConnection|NWListener|CFSocket|NSURLConnection|CFStreamCreatePairWithSocket|Darwin\.socket|Darwin\.connect)\b'

# 2. Zero tunneling / proxy tools
check_absent "No tunnel/proxy references (cloudflared, ngrok, frp)" \
    '(cloudflared|ngrok|\bfrp\b|frpc|localtunnel|bore\.pub)'

# 3. Zero auto-update / telemetry / crash reporting
check_absent "No auto-update (Sparkle) / crash reporting / analytics" \
    '(Sparkle|SUUpdater|Sentry|Crashlytics|Firebase|Mixpanel|Amplitude|PostHog)'

# 4. Zero AppleScript / Accessibility / Automation / privileged helper APIs
check_absent "No AppleScript / Automation / Accessibility / privileged helper APIs" \
    '(NSAppleScript|OSAScript|osascript|AXIsProcessTrusted|SMJobBless|AuthorizationExecuteWithPrivileges|sudo)'

# 5. Zero shell invocation (`sh -c` / `/bin/sh` / `/bin/zsh`)
check_absent "No shell invocation via Process (/bin/sh, /bin/zsh, /usr/bin/env)" \
    'executableURL.*(/bin/sh|/bin/zsh|/bin/bash|/usr/bin/env)'

# 6. Zero log file writing (FileHandle writing or Data.write in Sources)
check_absent "No log file writing to disk in Sources" \
    '(\.write\(to:|FileHandle\(forWriting|createFile\(atPath:)'

# 7. Whitelisted external commands strictly /usr/sbin/lsof and /bin/ps
check_present "AllowedSystemCommand whitelists /usr/sbin/lsof" '"/usr/sbin/lsof"' "$SOURCES_DIR/PortScopeCore/SystemCommandRunner.swift"
check_present "AllowedSystemCommand whitelists /bin/ps" '"/bin/ps"' "$SOURCES_DIR/PortScopeCore/SystemCommandRunner.swift"

# Check Process() is ONLY instantiated inside SystemCommandRunner.swift
PROCESS_FILES="$(grep -rl 'Process()' "$SOURCES_DIR" || true)"
if [[ "$PROCESS_FILES" == "$SOURCES_DIR/PortScopeCore/SystemCommandRunner.swift" ]]; then
    echo "[PASS] Process() is exclusively encapsulated in SystemCommandRunner.swift"
    PASS=$((PASS + 1))
else
    echo "[FAIL] Unexpected Process() usage: $PROCESS_FILES"
    FAIL=$((FAIL + 1))
fi

# 8. Zero third-party SPM dependencies in Package.swift
if grep -q 'dependencies: \[' "$ROOT_DIR/Package.swift" && grep -q '\.package(' "$ROOT_DIR/Package.swift"; then
    echo "[FAIL] Package.swift contains external dependencies"
    FAIL=$((FAIL + 1))
else
    echo "[PASS] Package.swift has zero third-party dependencies"
    PASS=$((PASS + 1))
fi

# 9. Info.plist LSUIElement = true & no sandbox / privacy keys
check_present "Info.plist sets LSUIElement = true" '<key>LSUIElement</key>' "$ROOT_DIR/Resources/Info.plist"
if grep -qE '(NSAppleEventsUsageDescription|NSAccessibilityUsageDescription|com\.apple\.security\.app-sandbox)' "$ROOT_DIR/Resources/Info.plist"; then
    echo "[FAIL] Info.plist contains unexpected privacy or sandbox keys"
    FAIL=$((FAIL + 1))
else
    echo "[PASS] Info.plist requests zero privacy permissions and keeps App Sandbox off"
    PASS=$((PASS + 1))
fi

# 10. Binary linkage audit (if built)
if [[ -f "$BIN_PATH" ]]; then
    if /usr/bin/otool -L "$BIN_PATH" | grep -qiE '(Network\.framework|Sparkle|CFNetwork)'; then
        echo "[FAIL] Binary links unexpected network/updater framework"
        /usr/bin/otool -L "$BIN_PATH"
        FAIL=$((FAIL + 1))
    else
        echo "[PASS] Compiled binary links zero Network/CFNetwork/third-party frameworks"
        PASS=$((PASS + 1))
    fi
fi

echo "=== Audit Result: $PASS passed, $FAIL failed ==="
if [[ "$FAIL" -ne 0 ]]; then
    exit 1
fi
