@echo off
setlocal

set "AVD_NAME=%~1"
if "%AVD_NAME%"=="" set "AVD_NAME=scamshield_api34"

set "EMU_EXE=%ANDROID_HOME%\emulator\emulator.exe"
if not exist "%EMU_EXE%" set "EMU_EXE=%LOCALAPPDATA%\Android\Sdk\emulator\emulator.exe"

if not exist "%EMU_EXE%" (
    echo [ERROR] Khong tim thay emulator.exe. Kiem tra lai ANDROID_HOME.
    pause
    exit /b 1
)

if /i "%~2"=="--dry-run" (
    echo [DRY-RUN] "%EMU_EXE%" -avd %AVD_NAME% -no-snapshot-load
    "%EMU_EXE%" -list-avds
    exit /b 0
)

set "ADB_EXE=%ANDROID_HOME%\platform-tools\adb.exe"
if not exist "%ADB_EXE%" set "ADB_EXE=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if exist "%ADB_EXE%" "%ADB_EXE%" start-server >nul 2>&1

echo Dang khoi dong may ao Android: %AVD_NAME% ...
start "ScamShield AVD (%AVD_NAME%)" "%EMU_EXE%" -avd %AVD_NAME% -no-snapshot-load
exit /b 0
