#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
arch="$(uname -m)"
echo "Building AIMO macOS native app for $arch"

bin_path=""
if swift package dump-package >/dev/null 2>&1; then
  swift test
  swift build -c release
  bin_path=".build/release/AimoMac"
else
  echo "检测到本机 SwiftPM 不可用（仅 Command Line Tools 环境），切换至 swiftc 全模块直编。" >&2
  mkdir -p .build/direct .build/ModuleCache
  sdk_path="$(xcrun --show-sdk-path)"
  vfs_args=()
  clt_swift_inc="/Library/Developer/CommandLineTools/usr/include/swift"
  if [[ -f "$clt_swift_inc/module.modulemap" && -f "$clt_swift_inc/bridging.modulemap" ]]; then
    : > .build/direct/empty.modulemap
    cat > .build/direct/clt-fix.yaml <<EOF
version: 0
roots:
  - name: "$clt_swift_inc"
    type: directory
    contents:
      - name: "bridging.modulemap"
        type: file
        external-contents: "$PWD/.build/direct/empty.modulemap"
EOF
    vfs_args=(-vfsoverlay .build/direct/clt-fix.yaml -Xcc -ivfsoverlay -Xcc .build/direct/clt-fix.yaml)
  fi
  modcache="${AIMO_MODCACHE:-$PWD/.build/ModuleCache}"
  mkdir -p "$modcache"
  swiftc -whole-module-optimization -O -swift-version 5 -parse-as-library \
    -target "${arch}-apple-macosx14.0" \
    -sdk "$sdk_path" \
    "${vfs_args[@]}" \
    -module-cache-path "$modcache" \
    -module-name AimoMac \
    -framework AppKit -framework SwiftUI -framework AuthenticationServices \
    -framework Security -framework CryptoKit -framework AVKit -framework AVFoundation -framework PDFKit \
    -framework Vision -framework ImageIO -framework ServiceManagement -framework Network -framework Carbon \
    -o .build/direct/AimoMac \
    $(find Sources/AimoMac -name '*.swift' | sort)
  bin_path=".build/direct/AimoMac"
fi

app_name="${AIMO_APP_NAME:-AIMO.app}"
app=".build/$app_name"
icons=".build/AppIcon.iconset"
rm -rf "$app" "$icons"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp "$bin_path" "$app/Contents/MacOS/AimoMac"
cp Info.plist "$app/Contents/"
if [[ -f "../client/src-tauri/tauri.conf.json" ]]; then
  app_version="$(python3 -c 'import json; print(json.load(open("../client/src-tauri/tauri.conf.json"))["version"])' 2>/dev/null || true)"
  if [[ -n "$app_version" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${app_version}" "$app/Contents/Info.plist"
  fi
fi

icon_png="../client/src-tauri/icons/icon.png"
icon_icns="../client/src-tauri/icons/icon.icns"
if [[ -f "$icon_png" ]]; then
  cp "$icon_png" "$app/Contents/Resources/brand-logo.png"
fi
if [[ -f "$icon_icns" ]]; then
  # Use the macOS HIG-padded .icns (81% squircle with ~10% transparent safe margin)
  cp "$icon_icns" "$app/Contents/Resources/AppIcon.icns"
elif [[ -f "$icon_png" ]]; then
  for dim in 16 32 128 256 512; do
    for scale in 1 2; do
      size=$((dim * scale))
      if [[ "$size" -gt 512 ]]; then
        continue
      fi
      suffix=""
      if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
      sips -Z "$size" "$icon_png" --out "$icons/icon_${dim}x${dim}${suffix}.png" >/dev/null
    done
  done
  iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
fi

identity="${AIMO_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/{if (!found++) print $2}')"
fi
if [[ -z "$identity" ]]; then
  echo '没有可用的 Apple Development 身份，仅进行本地临时签名（ad-hoc）。' >&2
  identity="-"
fi

if [[ "$identity" == "-" ]]; then
  codesign --force --sign - --timestamp=none "$app"
else
  codesign --force --sign "$identity" --timestamp=none --options runtime "$app"
fi
codesign --verify --strict --verbose "$app"
echo "Built $PWD/$app"
