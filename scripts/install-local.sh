#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
./scripts/build-desktop.sh
if pgrep -x DesktopNotes >/dev/null; then
    print '请先退出便签，再安装更新。' >&2
    exit 1
fi
if [[ -e '/Applications/便签.app' ]]; then
    identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' '/Applications/便签.app/Contents/Info.plist')
    [[ "$identifier" == 'local.personal.desktopnotes' ]] || { print '同名应用不属于本项目，停止覆盖。' >&2; exit 1; }
fi
ditto 'dist/便签.app' '/Applications/便签.app'
swift -module-cache-path .build/module-cache scripts/create-alias.swift
codesign --verify --deep --strict '/Applications/便签.app'
print '已安装：/Applications/便签.app；桌面替身：便签'
