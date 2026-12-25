#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/output/波吉助手.app"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
dst="$tmp/波吉助手.app/Contents"
mkdir -p "$dst/MacOS" "$dst/Resources"
cat > "$dst/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>波吉助手</string>
<key>CFBundleIdentifier</key><string>com.boji.computer</string>
<key>CFBundleExecutable</key><string>BojiComputer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
assets=ios/Boji/Assets.xcassets
for n in AgentConnectedSuccess AgentInvitation AgentApprovalHandshake; do
  cp "$assets/$n.imageset/illustration.png" "$dst/Resources/$n.png"
done
cp "$assets/AgentLogoCodex.imageset/icon.png" "$dst/Resources/codex.png"
cp "$assets/AgentLogoAntigravity.imageset/icon.png" "$dst/Resources/antigravity.png"
cp "$assets/AgentLogoClaude.imageset/icon.png" "$dst/Resources/claude.png"
cp "$assets/AgentLogoCursor.imageset/icon.png" "$dst/Resources/cursor.png"
cp "$assets/AgentLogoCopilot.imageset/icon.png" "$dst/Resources/copilot.png"
cp "$assets/AgentLogoOpenCode.imageset/icon.png" "$dst/Resources/opencode.png"
cp "$assets/AgentLogoKimi.imageset/icon.png" "$dst/Resources/kimi.png"
cp "$assets/AgentLogoQwen.imageset/icon.png" "$dst/Resources/qwen.png"
cp "$assets/AgentLogoDeepSeek.imageset/icon.png" "$dst/Resources/dsh.png"
cp "$assets/AgentLogoGemini.imageset/icon.png" "$dst/Resources/gemini.png"
cp "$assets/AgentLogoGrokBuild.imageset/icon.png" "$dst/Resources/grok_build.png"
cp "$assets/AgentLogoAmp.imageset/icon.png" "$dst/Resources/amp.png"
cp "$assets/AgentLogoDroid.imageset/icon.png" "$dst/Resources/droid.png"
cp "$assets/AgentLogoPi.imageset/icon.png" "$dst/Resources/pi.png"
cp "$assets/AgentLogoCcr.imageset/icon.png" "$dst/Resources/ccr.png"
cp website/public/assets/logo.png "$dst/Resources/logo.png"
builder="$(node -p "require.resolve('esbuild',{paths:[require.resolve('tsx')]})")"
node -e 'require(process.argv[1]).buildSync({entryPoints:["scripts/computer.ts"],platform:"node",target:"node22",bundle:true,format:"cjs",outfile:process.argv[2]})' "$builder" "$dst/Resources/worker.cjs"
swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" mac/Computer/Assistant.swift mac/Computer/GrokHandoff.swift mac/Computer/GrokAutomation.swift -o "$dst/MacOS/BojiComputer"
codesign --force --sign - "$tmp/波吉助手.app"
codesign --verify --deep --strict "$tmp/波吉助手.app"
mkdir -p output
if [[ -d "$app" ]]; then mv "$app" "$tmp/old.app"; fi
mv "$tmp/波吉助手.app" "$app"
echo "$app"
