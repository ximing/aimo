#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
output="entry/build/default/outputs/default"
# An external signer takes the HAP after Hvigor's package checks.
if [[ "${1:-}" == "--unsigned" ]]; then
  mode="${2:-debug}"
  if [[ "$mode" != debug && "$mode" != release ]] || (( $# > 2 )); then
    echo "Usage: bash scripts/build.sh --unsigned [debug|release]" >&2
    exit 2
  fi
  if [[ -n "${DEVECO_CLI_CLT_PATH:-}" ]]; then
    clt="$DEVECO_CLI_CLT_PATH"
    export DEVECO_SDK_HOME="$clt/sdk"
    export JAVA_HOME="$clt/tool/jre.app/Contents/Home"
    export PATH="$clt/tool/node/bin:$clt/ohpm/bin:$JAVA_HOME/bin:$PATH"
    hvigor="${HVIGORW:-$clt/hvigor/bin/hvigorw}"
  else
    echo "请将 DEVECO_CLI_CLT_PATH 指向 HarmonyOS 26 Command Line Tools 目录。" >&2
    exit 2
  fi
  "$hvigor" --mode module -p product=default -p module=entry@default -p buildMode="$mode" \
    default@PackageHap default@PackingCheck --no-daemon
  test -s "$output/entry-default-unsigned.hap"
  echo "待独立签名的 HAP 位于 $root/$output/entry-default-unsigned.hap"
  exit 0
fi
IDE="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$IDE/sdk}"
export JAVA_HOME="${JAVA_HOME:-$IDE/jbr/Contents/Home}"
export PATH="$IDE/tools/node/bin:$IDE/tools/ohpm/bin:$JAVA_HOME/bin:$PATH"
hvigor="${HVIGORW:-$IDE/tools/hvigor/bin/hvigorw}"
temp=""
function clean_verification_directory() {
  if [[ -n "$temp" ]]; then
    cd "$root"
    node -e 'require("node:fs").rmSync(process.argv[1], { recursive: true })' "$temp"
  fi
}
trap clean_verification_directory EXIT
if [[ "${1:-}" == "--check-sdk22" ]]; then
  shift
  # Build a clean, unsigned copy. Never lower the product's actual minimum or copy local signing data.
  temp="$(mktemp -d "${TMPDIR:-/tmp}/aimo-check.XXXXXX")"
  mkdir -p "$temp/entry" "$root/build/check-sdk22"
  cp -R AppScope hvigor hvigorfile.ts oh-package.json5 "$temp/"
  cp -R entry/src entry/build-profile.json5 entry/oh-package.json5 entry/hvigorfile.ts "$temp/entry/"
  node scripts/check-profile.mjs "$temp"
  cd "$temp"
fi
"$hvigor" --mode module -p product=default -p module=entry@default -p buildMode=debug assembleHap --no-daemon "$@"
if [[ -n "${temp:-}" ]]; then
  cp "$output/entry-default-unsigned.hap" "$root/build/check-sdk22/"
  echo "仅供 API 22 编译验证，未签名。输出在 $root/build/check-sdk22/"
fi
