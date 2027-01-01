#!/usr/bin/env bash
#
# Builds and tests the Windows app from WSL, with a toolchain on the Windows
# side. Sources are copied there first: Windows tools are slow on \\wsl$.
#
# STACKNUDGE_WIN_DEV: folder holding Qt/ and venv/ (see qt/README.md).

set -euo pipefail

DEV="${STACKNUDGE_WIN_DEV:?set STACKNUDGE_WIN_DEV to the toolchain folder, e.g. /mnt/c/Users/you/stack-nudge-dev}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_WIN="$(wslpath -w "$DEV")"

mkdir -p "$DEV/src/assets"
rsync -a --delete "$REPO/phrases/" "$DEV/src/phrases/"
rsync -a --delete "$REPO/qt/" "$DEV/src/qt/"
cp "$REPO/assets/logo.png" "$DEV/src/assets/"

cat > "$DEV/build.cmd" <<CMD
@echo off
set PATH=$DEV_WIN\\Qt\\Tools\\mingw1310_64\\bin;$DEV_WIN\\Qt\\6.8.3\\mingw_64\\bin;$DEV_WIN\\venv\\Scripts;%PATH%
cd /d $DEV_WIN
cmake -S src\\qt -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=$DEV_WIN\\Qt\\6.8.3\\mingw_64 -DCMAKE_CXX_COMPILER=g++ || exit /b 1
cmake --build build || exit /b 1
ctest --test-dir build --output-on-failure -j 4 || exit /b 1
if not exist dist mkdir dist
del dist\\*.old.exe 2>nul
if exist dist\\stack-nudge.exe ren dist\\stack-nudge.exe stack-nudge.%RANDOM%.old.exe || exit /b 1
if exist dist\\stack-nudge-hook.exe ren dist\\stack-nudge-hook.exe stack-nudge-hook.%RANDOM%.old.exe || exit /b 1
copy /y build\\stack-nudge.exe dist >nul || exit /b 1
copy /y build\\stack-nudge-hook.exe dist >nul || exit /b 1
if not exist dist\\Qt6Core.dll windeployqt --release --no-translations --qmldir src\\qt\\app\\qml dist\\stack-nudge.exe dist\\stack-nudge-hook.exe >nul || exit /b 1
echo Built $DEV_WIN\\dist
CMD
cd "$DEV" && cmd.exe /c build.cmd
