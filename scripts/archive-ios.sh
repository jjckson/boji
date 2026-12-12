#!/bin/zsh
# 归档并上传到 TestFlight。需要本机已登录能访问 App Store Connect 的 Apple ID（Xcode › Settings › Accounts）。
# 用法：scripts/archive-ios.sh [--no-upload] [--build-number N]
# 只归档不上传时加 --no-upload，IPA 会导出到 ios/build/export/。
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
UPLOAD=1; BUILD_NUMBER=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-upload) UPLOAD=0;;
    --build-number) BUILD_NUMBER="$2"; shift;;
    *) echo "未知参数：$1" >&2; exit 1;;
  esac
  shift
done
python3 scripts/generate-xcode-project.py
ARCHIVE=ios/build/Boji.xcarchive
rm -rf "$ARCHIVE" ios/build/export
EXTRA=()
if [[ -n "$BUILD_NUMBER" ]]; then EXTRA+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER"); fi
xcodebuild -project ios/Boji.xcodeproj -scheme Boji -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" -allowProvisioningUpdates archive "${EXTRA[@]}"
if [[ $UPLOAD -eq 1 ]]; then
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ios/ExportOptions.plist -exportPath ios/build/export -allowProvisioningUpdates
  echo "已上传到 App Store Connect，稍后在 TestFlight 处理完成后可分发。"
else
  /usr/libexec/PlistBuddy -c 'Set :destination export' ios/ExportOptions.plist
  trap '/usr/libexec/PlistBuddy -c "Set :destination upload" ios/ExportOptions.plist' EXIT
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ios/ExportOptions.plist -exportPath ios/build/export -allowProvisioningUpdates
  echo "IPA 已导出到 ios/build/export/"
fi
