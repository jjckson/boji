#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
label=com.boji.computer.login
app="$HOME/Applications/波吉助手.app"
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
if [[ "${1:-}" == --disable-login ]]; then
  launchctl bootout "$domain/$label" 2>/dev/null || true
  if [[ -f "$plist" ]]; then mv "$plist" "$plist.disabled"; fi
  exit 0
fi
if [[ "${1:-}" != --stage ]]; then bash scripts/build-computer-mac.sh; fi
codesign --verify --deep --strict output/波吉助手.app
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -e "$app" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == com.boji.computer ]] || exit 1
  if pgrep -x BojiComputer >/dev/null; then echo '请从菜单栏退出波吉助手再更新。'; exit 1; fi
fi
stage="$(mktemp -d "$HOME/Applications/.boji.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto output/波吉助手.app "$stage/波吉助手.app"
codesign --verify --deep --strict "$stage/波吉助手.app"
plutil -create xml1 "$stage/login.plist"
plutil -insert Label -string "$label" "$stage/login.plist"
plutil -insert RunAtLoad -bool YES "$stage/login.plist"
plutil -insert ProgramArguments -array "$stage/login.plist"
i=0
for arg in /usr/bin/open -gj "$app" --args --background; do
  plutil -insert "ProgramArguments.$i" -string "$arg" "$stage/login.plist"
  i=$((i+1))
done
plutil -lint "$stage/login.plist"
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
if ! mv "$stage/波吉助手.app" "$app"; then
  if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
  exit 1
fi
mv "$stage/login.plist" "$plist"
if [[ "${1:-}" != --stage ]]; then
  launchctl bootout "$domain/$label" 2>/dev/null || true
  launchctl enable "$domain/$label"
  launchctl bootstrap "$domain" "$plist"
  launchctl print "$domain/$label" >/dev/null
fi
echo "已安装 $app"
