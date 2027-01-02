#!/usr/bin/env bash
#
# Builds and tests the Windows app from WSL, with a toolchain on the Windows
# side. Sources are copied there first: Windows tools are slow on \\wsl$.
#
# build-windows.sh [installer]
#
# STACKNUDGE_WIN_DEV: folder holding Qt/ and venv/ (see qt/README.md).

set -euo pipefail

DEV="${STACKNUDGE_WIN_DEV:?set STACKNUDGE_WIN_DEV to the toolchain folder, e.g. /mnt/c/Users/you/stack-nudge-dev}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

mkdir -p "$DEV/src/assets"
rsync -a --delete "$REPO/phrases/" "$DEV/src/phrases/"
rsync -a --delete "$REPO/qt/" "$DEV/src/qt/"
cp "$REPO/assets/logo.png" "$DEV/src/assets/"

cp "$REPO/LICENSE" "$DEV/src/"

cd "$DEV" && cmd.exe /c 'src\qt\build.cmd' . "$@"
