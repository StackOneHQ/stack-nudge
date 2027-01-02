#!/usr/bin/env bash
#
# Puts Qt inside a built StackNudgeQt.app and zips it.
#
# package-macos.sh <build folder> <Qt folder> <out.zip>
#
# Signed ad hoc, which is all it takes to run on the Mac that built it. Anywhere
# else macOS asks first, until releases sign it as they do the Swift app.

set -euo pipefail

build="$1"
qt="$2"
zip="$3"
app="$build/StackNudgeQt.app"

"$qt/bin/macdeployqt" "$app" \
  -qmldir="$(dirname "${BASH_SOURCE[0]}")/app/qml" \
  -executable="$app/Contents/MacOS/stack-nudge-hook" \
  -verbose=1
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
# Through Qt's own copy inside the app, so it also shows that is whole.
QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
  "$app/Contents/MacOS/StackNudgeQt" --screenshot "$build/packaged.png"
ditto -c -k --keepParent "$app" "$zip"
