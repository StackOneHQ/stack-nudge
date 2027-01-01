@echo off
rem Builds and tests the Windows app, and leaves a runnable copy in dist\.
rem   build.cmd <folder> [installer]
rem <folder> holds Qt\ and the other tools (see README.md), and gets build\ and
rem dist\. With "installer" it makes dist-installer\ too, which needs inno\.
setlocal
set DEV=%~f1
set SRC=%~dp0
set QT=%DEV%\Qt\6.8.3\mingw_64
set PATH=%DEV%\Qt\Tools\mingw1310_64\bin;%QT%\bin;%DEV%\venv\Scripts;%PATH%
cd /d "%DEV%" || exit /b 1
cmake -S "%SRC%." -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="%QT%" -DCMAKE_CXX_COMPILER=g++ || exit /b 1
cmake --build build || exit /b 1
ctest --test-dir build --output-on-failure -j 4 || exit /b 1
if not exist dist mkdir dist
rem A copy that's running can be renamed but not replaced.
del dist\*.old.exe 2>nul
if exist dist\stack-nudge.exe ren dist\stack-nudge.exe stack-nudge.%RANDOM%.old.exe || exit /b 1
if exist dist\stack-nudge-hook.exe ren dist\stack-nudge-hook.exe stack-nudge-hook.%RANDOM%.old.exe || exit /b 1
copy /y build\stack-nudge.exe dist >nul || exit /b 1
copy /y build\stack-nudge-hook.exe dist >nul || exit /b 1
if not exist dist\Qt6Core.dll windeployqt --release --no-translations --qmldir "%SRC%app\qml" dist\stack-nudge.exe dist\stack-nudge-hook.exe >nul || exit /b 1
echo Built %DEV%\dist
if not "%2"=="installer" exit /b 0
inno\ISCC.exe /Q "/DDist=%DEV%\dist" "/O%DEV%\dist-installer" build\stack-nudge.iss || exit /b 1
echo Built %DEV%\dist-installer
