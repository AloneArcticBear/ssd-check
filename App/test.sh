#!/bin/bash
#claude
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 Sources/Scanner.swift Sources/Rules.swift Sources/Trash.swift Sources/InstalledApps.swift Sources/AIText.swift Sources/Selection.swift Sources/Unlock.swift Sources/Sorting.swift Sources/OtherUsers.swift Sources/EmptyTrash.swift Sources/Language.swift Sources/Watcher.swift Sources/Space.swift Sources/Updater.swift Sources/Snapshots.swift Sources/Duplicates.swift Sources/Uninstall.swift Sources/Treemap.swift Sources/History.swift Sources/Exceptions.swift Sources/SpaceAlarm.swift Sources/CloudFiles.swift Tests/main.swift -o "$work/test"
"$work/test"
