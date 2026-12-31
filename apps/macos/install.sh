#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

src="$PWD/.build/AIMO.app"
dest="$HOME/Applications/AIMO.app"
backups="$HOME/Library/Application Support/plus.aimo.notes.mac/Backups"

if [[ ! -d "$src" ]]; then
  echo "未找到构建产物 $src，请先运行 ./build.sh" >&2
  exit 1
fi

if pgrep -f "$dest/Contents/MacOS/AimoMac" >/dev/null 2>&1; then
  echo "正在退出旧版 AIMO 原生客户端..."
  pkill -TERM -f "$dest/Contents/MacOS/AimoMac" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6; do
    if ! pgrep -f "$dest/Contents/MacOS/AimoMac" >/dev/null 2>&1; then break; fi
    sleep 0.3
  done
  if pgrep -f "$dest/Contents/MacOS/AimoMac" >/dev/null 2>&1; then
    pkill -KILL -f "$dest/Contents/MacOS/AimoMac" >/dev/null 2>&1 || true
    sleep 0.3
  fi
fi

mkdir -p "$HOME/Applications" "$backups"
if [[ -d "$dest" ]]; then
  stamp="$(date +%Y%m%d-%H%M%S)"
  backup="$backups/AIMO-$stamp.app"
  mv "$dest" "$backup"
  echo "已备份旧版至 $backup"
fi

cp -R "$src" "$dest"
codesign --verify --strict "$dest"
echo "已安装 $dest（与 /Applications/AIMO.app 独立并行）"
