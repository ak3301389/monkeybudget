@echo off
setlocal EnableExtensions
chcp 65001 >nul
cd /d D:\APP\home_budget_mob

set "PUBSPEC=pubspec.yaml"
set "APK_SRC=build\app\outputs\flutter-apk\app-release.apk"
set "err="

if not exist "%PUBSPEC%" (
  set "err=%PUBSPEC% not found in %CD%"
  goto :fail
)

REM ===== 1. READ AND VALIDATE CURRENT VERSION =====
set "full_ver="
for /f "tokens=2" %%a in ('findstr /b /c:"version:" "%PUBSPEC%"') do set "full_ver=%%a"
if "%full_ver%"=="" (
  set "err=cannot find version line in %PUBSPEC%"
  goto :fail
)

set "ver_part="
set "old_build="
for /f "tokens=1,2 delims=+" %%a in ("%full_ver%") do (
  set "ver_part=%%a"
  set "old_build=%%b"
)
if "%old_build%"=="" set "old_build=0"

set "major="
set "minor="
set "patch="
for /f "tokens=1-3 delims=." %%a in ("%ver_part%") do (
  set "major=%%a"
  set "minor=%%b"
  set "patch=%%c"
)

echo %major%.%minor%.%patch%| findstr /r /c:"^[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*$" >nul
if errorlevel 1 (
  set "err=invalid version %full_ver% in %PUBSPEC% (expected X.Y.Z+N)"
  goto :fail
)

echo %old_build%| findstr /r /c:"^[0-9][0-9]*$" >nul
if errorlevel 1 (
  set "err=invalid build number %old_build% in %PUBSPEC%"
  goto :fail
)

REM ===== 2. ASK VERSION TYPE AND VALIDATE INPUT =====
echo.
echo Current version: %major%.%minor%.%patch%+%old_build%
echo.
echo Vyberite tip izmeneniya:
echo 1 - Ispravlenie (Patch)
echo 2 - Novaya funkciya (Minor)
echo 3 - Krupnoe izmenenie (Major)
echo 4 - Prosto peresborka (Build)
set "version_type="
set /p "version_type=Tip (1-4 / patch / minor / major / build): "

REM normalizaciya vvoda: cifra ili slovo
if /i "%version_type%"=="1" set "version_type=patch"
if /i "%version_type%"=="2" set "version_type=minor"
if /i "%version_type%"=="3" set "version_type=major"
if /i "%version_type%"=="4" set "version_type=build"

set "new_major=%major%"
set "new_minor=%minor%"
set "new_patch=%patch%"

if /i "%version_type%"=="patch" (
  set /a new_patch=patch+1
) else if /i "%version_type%"=="minor" (
  set /a new_minor=minor+1
  set "new_patch=0"
) else if /i "%version_type%"=="major" (
  set /a new_major=major+1
  set "new_minor=0"
  set "new_patch=0"
) else if /i "%version_type%"=="build" (
  rem izmenyaetsya tolko build-nomer
) else (
  set "err=wrong version type input. Use 1-4 or patch/minor/major/build"
  goto :fail
)

set /a build_num=old_build+1
if not defined build_num (
  set "err=cannot increment build number %old_build%"
  goto :fail
)
set "new_ver=%new_major%.%new_minor%.%new_patch%+%build_num%"
set "VERSION=%new_major%.%new_minor%.%new_patch%"

set "comment="
set /p "comment=Comment: "

echo.
echo New version: %new_ver%
echo.

REM ===== 3. WRITE NEW VERSION INTO pubspec.yaml (UTF-8) =====
powershell -NoProfile -Command "$p='%PUBSPEC%'; $t=Get-Content -LiteralPath $p -Raw -Encoding UTF8; if ($null -eq $t) { exit 1 }; $t=[regex]::Replace($t,'(?m)^version:[^\r\n]*','version: %new_ver%'); [System.IO.File]::WriteAllText($p,$t,(New-Object System.Text.UTF8Encoding($false))); exit 0"
if errorlevel 1 (
  set "err=failed to write version %new_ver% to %PUBSPEC%"
  goto :fail
)

set "check_ver="
for /f "tokens=2" %%a in ('findstr /b /c:"version:" "%PUBSPEC%"') do set "check_ver=%%a"
if not "%check_ver%"=="%new_ver%" (
  set "err=%PUBSPEC% contains version %check_ver%, expected %new_ver%"
  goto :fail
)

REM ===== 3b. PREPEND ENTRY TO version_history.txt (newest on top, UTF-8 without BOM) =====
set "HISTORY_NEW=v%new_major%.%new_minor%.%new_patch%.%build_num% - %comment%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$full=[System.IO.Path]::Combine((Get-Location).Path,'version_history.txt'); $new=([string]$env:HISTORY_NEW).TrimEnd(); $nl=[string][char]13+[string][char]10; $old=''; if (Test-Path -LiteralPath $full) { $old=[System.IO.File]::ReadAllText($full,[System.Text.Encoding]::UTF8) }; [System.IO.File]::WriteAllText($full, $new + $nl + $old, (New-Object System.Text.UTF8Encoding($false))); $chk=([System.IO.File]::ReadAllLines($full,[System.Text.Encoding]::UTF8))[0]; if ($chk.TrimEnd() -ne $new) { exit 1 }; exit 0"
if errorlevel 1 (
  set "err=failed to prepend version entry to version_history.txt"
  goto :fail
)

REM ===== 4. BUILD APK =====
echo.
echo === BUILDING APK ===
call D:\flutter\bin\flutter.bat build apk --release --no-tree-shake-icons
if errorlevel 1 (
  set "err=APK build failed"
  goto :fail
)
if not exist "%APK_SRC%" (
  set "err=APK file not found: %APK_SRC%"
  goto :fail
)

if not exist "release" mkdir "release"
set "apk_name=homebudget.v%new_major%.%new_minor%.%new_patch%.%build_num%.apk"
copy /y "%APK_SRC%" "release\%apk_name%" >nul
if errorlevel 1 (
  set "err=failed to copy APK to release\%apk_name%"
  goto :fail
)
if not exist "release\%apk_name%" (
  set "err=APK copy produced no file: release\%apk_name%"
  goto :fail
)
echo Done! APK: release\%apk_name%

REM ===== 5. BUILD WEB =====
echo.
echo === BUILDING WEB ===
call D:\flutter\bin\flutter.bat build web --release --no-tree-shake-icons
if errorlevel 1 (
  set "err=Web build failed"
  goto :fail
)
if not exist "build\web\index.html" (
  set "err=Web build output not found: build\web\index.html"
  goto :fail
)
echo Done! Web: build\web\

REM ===== 6. DEPLOY WEB TO FIREBASE =====
echo.
echo === DEPLOY TO FIREBASE ===
call "C:\Users\33013\AppData\Roaming\npm\firebase.cmd" deploy --only hosting:monkeybudget
if errorlevel 1 (
  echo FIREBASE ERROR!
) else (
  echo Deployed to https://monkeybudget.web.app
)

REM ===== 6b. BUILD WINDOWS + INSTALLER =====
echo.
echo === BUILDING WINDOWS ===
call D:\flutter\bin\flutter.bat build windows --release --no-tree-shake-icons
if errorlevel 1 (
  set "err=Windows build failed"
  goto :fail
)
if not exist "build\windows\x64\runner\Release\home_budget.exe" (
  set "err=Windows build output not found: build\windows\x64\runner\Release\home_budget.exe"
  goto :fail
)

echo.
echo === BUILDING WINDOWS INSTALLER ===
set "ISCC="
if exist "%ProgramFiles(x86)%\Inno Setup 7\ISCC.exe" set "ISCC=%ProgramFiles(x86)%\Inno Setup 7\ISCC.exe"
if not defined ISCC if exist "%ProgramFiles%\Inno Setup 7\ISCC.exe" set "ISCC=%ProgramFiles%\Inno Setup 7\ISCC.exe"
if not defined ISCC if exist "D:\Inno Setup 7\ISCC.exe" set "ISCC=D:\Inno Setup 7\ISCC.exe"
if not defined ISCC if exist "%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not defined ISCC if exist "%ProgramFiles%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not defined ISCC if exist "D:\Inno Setup 6\ISCC.exe" set "ISCC=D:\Inno Setup 6\ISCC.exe"
if not defined ISCC for %%I in (ISCC.exe) do set "ISCC=%%~$PATH:I"
if not defined ISCC (
  echo Inno Setup 6 not found! Install it from https://jrsoftware.org/isdl.php
  echo Then re-run: ISCC.exe /DMyAppVersion=%VERSION% windows_installer.iss
) else (
  echo Using compiler: %ISCC%
  "%ISCC%" /DMyAppVersion=%VERSION% windows_installer.iss
  if errorlevel 1 (
    echo WINDOWS INSTALLER ERROR!
  ) else (
    echo Done! Installer: release\HomeBudget_Setup_v%VERSION%.exe
  )
)

REM ===== 7. GIT PUSH =====
echo.
echo === GIT PUSH ===
git add .
if errorlevel 1 (
  set "err=git add failed"
  goto :fail
)
git commit -m "v%new_major%.%new_minor%.%new_patch%+%build_num% - %comment%"
if errorlevel 1 (
  set "err=git commit failed"
  goto :fail
)
git push
if errorlevel 1 (
  set "err=git push failed"
  goto :fail
)

REM ===== 8. GITHUB RELEASE =====
echo.
echo === GITHUB RELEASE ===
set RELEASE_FILES="release\%apk_name%"
if exist "release\HomeBudget_Setup_v%VERSION%.exe" set RELEASE_FILES=%RELEASE_FILES% "release\HomeBudget_Setup_v%VERSION%.exe"
gh release create v%new_major%.%new_minor%.%new_patch%+%build_num% %RELEASE_FILES% --title "v%new_major%.%new_minor%.%new_patch%" --notes "%comment%"
if errorlevel 1 (
  echo RELEASE ERROR!
) else (
  echo Release created on GitHub!
)

echo.
echo === ALL DONE ===
echo APK: release\%apk_name%
echo Web: https://monkeybudget.web.app
echo Windows: release\HomeBudget_Setup_v%VERSION%.exe
if exist "release\HomeBudget_Setup_v%VERSION%.exe" (
  start "" explorer /select,"%CD%\release\HomeBudget_Setup_v%VERSION%.exe"
) else (
  start "" explorer "%CD%\release"
)
pause
exit /b 0

:fail
echo.
echo ERROR: %err%
pause
exit /b 1
