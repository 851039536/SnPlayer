@echo off
rem scripts/run.bat - prepare local Flutter/Android env, then run "flutter run" with all arguments.
rem Usage: scripts\run.bat [-d <device-id>] [other flutter run flags]
rem Env is only filled when missing; an already-configured shell keeps its own values.

setlocal enabledelayedexpansion

rem 1) Locate flutter: PATH first, then FLUTTER_HOME, then well-known local SDK locations.
set "FLUTTER_BIN="
for %%I in (flutter.bat) do if not defined FLUTTER_BIN if not "%%~$PATH:I"=="" set "FLUTTER_BIN=%%~$PATH:I"
if not defined FLUTTER_BIN if defined FLUTTER_HOME if exist "%FLUTTER_HOME%\bin\flutter.bat" set "FLUTTER_BIN=%FLUTTER_HOME%\bin\flutter.bat"
if not defined FLUTTER_BIN if exist "E:\dev\flutter\bin\flutter.bat" set "FLUTTER_BIN=E:\dev\flutter\bin\flutter.bat"
if not defined FLUTTER_BIN if exist "E:\flutter\flutter\bin\flutter.bat" set "FLUTTER_BIN=E:\flutter\flutter\bin\flutter.bat"
if not defined FLUTTER_BIN (
    echo [run] flutter not found. Install Flutter, put it on PATH, or set FLUTTER_HOME.
    exit /b 1
)
for %%I in ("%FLUTTER_BIN%") do set "PATH=%%~dpI;%PATH%"

rem 2) Android SDK / JDK fallbacks.
if not defined ANDROID_HOME if defined ANDROID_SDK_ROOT set "ANDROID_HOME=%ANDROID_SDK_ROOT%"
if not defined ANDROID_HOME if exist "E:\dev\android-sdk\platform-tools\adb.exe" set "ANDROID_HOME=E:\dev\android-sdk"
if not defined ANDROID_HOME if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" set "ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk"
if defined ANDROID_HOME (
    set "ANDROID_SDK_ROOT=%ANDROID_HOME%"
    set "PATH=%ANDROID_HOME%\platform-tools;%PATH%"
)
if not defined JAVA_HOME if exist "E:\dev\jdk17\jdk-17.0.21.1+2\bin\java.exe" set "JAVA_HOME=E:\dev\jdk17\jdk-17.0.21.1+2"

rem 3) China mirrors, only when the caller did not set them.
if not defined PUB_HOSTED_URL set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
if not defined FLUTTER_STORAGE_BASE_URL set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

rem 4) Run, passing every argument through untouched.
echo [run] sdk=%FLUTTER_BIN%
echo [run] android=%ANDROID_HOME%
echo [run] java=%JAVA_HOME%
call "%FLUTTER_BIN%" run %*
endlocal
