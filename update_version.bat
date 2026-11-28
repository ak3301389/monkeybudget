@echo off
setlocal EnableExtensions
chcp 65001 >nul
cd /d D:\APP\home_budget_mob

set "PUBSPEC=pubspec.yaml"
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
set "cur_build="
for /f "tokens=1,2 delims=+" %%a in ("%full_ver%") do (
  set "ver_part=%%a"
  set "cur_build=%%b"
)
if "%cur_build%"=="" (
  set "err=build number is missing in version %full_ver% (expected X.Y.Z+N)"
  goto :fail
)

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
  set "err=invalid version part %ver_part% in %PUBSPEC% (expected X.Y.Z)"
  goto :fail
)

echo %cur_build%| findstr /r /c:"^[0-9][0-9]*$" >nul
if errorlevel 1 (
  set "err=invalid build number %cur_build% in %PUBSPEC%"
  goto :fail
)

echo Current version: %major%.%minor%.%patch%+%cur_build%

REM ===== 2. INCREMENT BUILD NUMBER =====
set /a build_num=cur_build+1
if not defined build_num (
  set "err=cannot increment build number %cur_build%"
  goto :fail
)
set "new_ver=%major%.%minor%.%patch%+%build_num%"

REM ===== 3. WRITE pubspec.yaml IN UTF-8 (no BOM, keep line endings) =====
powershell -NoProfile -Command "$p='%PUBSPEC%'; $t=Get-Content -LiteralPath $p -Raw -Encoding UTF8; if ($null -eq $t) { exit 1 }; $t=[regex]::Replace($t,'(?m)^version:[^\r\n]*','version: %new_ver%'); [System.IO.File]::WriteAllText($p,$t,(New-Object System.Text.UTF8Encoding($false))); exit 0"
if errorlevel 1 (
  set "err=failed to write %PUBSPEC%"
  goto :fail
)

REM ===== 4. VERIFY RESULT =====
set "check_ver="
for /f "tokens=2" %%a in ('findstr /b /c:"version:" "%PUBSPEC%"') do set "check_ver=%%a"
if not "%check_ver%"=="%new_ver%" (
  set "err=%PUBSPEC% contains version %check_ver%, expected %new_ver%"
  goto :fail
)

echo New version: %new_ver%
pause
exit /b 0

:fail
echo.
echo ERROR: %err%
pause
exit /b 1
