# pack-single.ps1 - build a single self-extracting launcher: NvCheckList.bat
# The output .bat contains everything: on first run it extracts the app to
# %LOCALAPPDATA%\NvCheckList, ensures Python 3 (auto-installs if missing),
# starts the local server and opens the browser.
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File pack-single.ps1
# Output: <this dir>\NvCheckList.bat

$ErrorActionPreference = 'Stop'

$src = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $src) { $src = Split-Path -Parent $PSCommandPath }
if (-not $src) { $src = (Get-Location).Path }
if (-not $src) { $src = (Get-Location).ProviderPath }
$out = Join-Path $src 'NvCheckList.bat'

Write-Host '============================================================'
Write-Host '  Building single-file launcher (NvCheckList.bat)'
Write-Host '============================================================'

$ver = 'v0.0.0'
$verFile = Join-Path $src 'version.json'
if (Test-Path $verFile) {
  $ver = (Get-Content -LiteralPath $verFile -Raw | ConvertFrom-Json).version
}
Write-Host ('  payload version: ' + $ver)

# ---- collect runtime files (exclude dev / build artifacts) ----
$skipNames = @('.gitignore', '.gitattributes', 'generate-version.py',
               'pack-release.bat', 'pack-release.ps1', 'pack-single.ps1',
               'pack-single.bat', 'NvCheckList.bat')
$files = Get-ChildItem -LiteralPath $src -Recurse -File | Where-Object {
  $_.FullName -notmatch '\\\.git\\' -and
  $_.FullName -notmatch '\\__pycache__\\' -and
  $_.Extension -ne '.zip' -and
  $_.Extension -ne '.pyc' -and
  ($skipNames -notcontains $_.Name)
}

# ---- zip to temp ----
Add-Type -AssemblyName System.IO.Compression.FileSystem
$tmpZip = Join-Path $env:TEMP ('nvcl_payload_' + [Guid]::NewGuid().ToString('N') + '.zip')
$zip = [System.IO.Compression.ZipFile]::Open($tmpZip, 'Create')
foreach ($f in $files) {
  $rel = $f.FullName.Substring($src.Length).TrimStart('\')
  [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $rel) | Out-Null
  Write-Host ('    + ' + $rel)
}
$zip.Dispose()
$zipSize = [math]::Round((Get-Item $tmpZip).Length / 1KB, 1)
Write-Host ('  zip size: ' + $zipSize + ' KB')

# ---- base64 encode, wrapped ----
$b64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($tmpZip))
Remove-Item -LiteralPath $tmpZip -Force

$wrapped = New-Object System.Text.StringBuilder
$chunk = 200
for ($i = 0; $i -lt $b64.Length; $i += $chunk) {
  $len = [Math]::Min($chunk, $b64.Length - $i)
  [void]$wrapped.AppendLine($b64.Substring($i, $len))
}

# ---- launcher header (ASCII only, no PS interpolation -> single-quoted here-string) ----
$header = @'
@echo off
setlocal EnableExtensions
title NvCheckList
set "PORT=8765"
set "APPDIR=%LOCALAPPDATA%\NvCheckList"
set "MARK=%APPDIR%\.nv_payload_version"
set "PAYVER=__NVVER__"
set "SELF=%~f0"
set "APP_URL=http://localhost:8765/"

echo ============================================================
echo   NvCheckList launcher  (%PAYVER%)
echo ============================================================

rem ---------- 1) extract the bundled app (first run / version changed) ----------
if not exist "%APPDIR%\server.py" goto :need_extract
if not exist "%MARK%" goto :need_extract
set "CURVER="
set /p CURVER=<"%MARK%"
if "%CURVER%"=="%PAYVER%" goto :have_app

:need_extract
echo   Extracting program files to %APPDIR% ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:SELF,[Text.Encoding]::ASCII);$m='__NV_PAYLOAD_BEGIN__';$i=$s.LastIndexOf($m);$b=$s.Substring($i+$m.Length);$b=$b -replace '[\s]','';$z=[Convert]::FromBase64String($b);$t=[IO.Path]::GetTempPath()+[Guid]::NewGuid().ToString('N')+'.zip';[IO.File]::WriteAllBytes($t,$z);if(Test-Path $env:APPDIR){Remove-Item $env:APPDIR -Recurse -Force};New-Item -ItemType Directory -Force -Path $env:APPDIR;$d=1;Expand-Archive -LiteralPath $t -DestinationPath $env:APPDIR -Force;Remove-Item $t -Force"
if errorlevel 1 (
  echo [ERROR] Failed to extract program files.
  echo         If a "NvCheckList Server" window is already running, close it and run again.
  pause
  exit /b 1
)
if not exist "%APPDIR%\server.py" (
  echo [ERROR] Extraction produced no server.py.
  pause
  exit /b 1
)
> "%MARK%" echo %PAYVER%
echo   Program files ready.

:have_app

rem ---------- 2) find Python 3 ----------
set "PYEXE="
set "PYARGS="
if exist "C:\Windows\py.exe" (
  set "PYEXE=C:\Windows\py.exe"
  set "PYARGS=-3"
  goto :python_ready
)
if exist "%LOCALAPPDATA%\Programs\Python\Python313\python.exe" (
  set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python313\python.exe"
  goto :python_ready
)
if exist "%LOCALAPPDATA%\Programs\Python\Python312\python.exe" (
  set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python312\python.exe"
  goto :python_ready
)
if exist "%LOCALAPPDATA%\Programs\Python\Python311\python.exe" (
  set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python311\python.exe"
  goto :python_ready
)
if exist "%LOCALAPPDATA%\Programs\Python\Python310\python.exe" (
  set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python310\python.exe"
  goto :python_ready
)
if exist "%ProgramFiles%\Python3\python.exe" (
  set "PYEXE=%ProgramFiles%\Python3\python.exe"
  goto :python_ready
)
for /d %%d in ("%LOCALAPPDATA%\Programs\Python\Python3*") do (
  if exist "%%d\python.exe" (
    set "PYEXE=%%d\python.exe"
    goto :python_ready
  )
)
for %%p in (python.exe) do (
  if not "%%~$PATH:p"=="" (
    set "PYEXE=%%~$PATH:p"
    goto :python_ready
  )
)

rem ---------- 3) auto-install Python 3 ----------
echo.
echo   Python 3 not found - installing it automatically (needs internet).
set "PYVER=3.12.7"
set "PYURL=https://www.python.org/ftp/python/%PYVER%/python-%PYVER%-amd64.exe"
set "PYIN=%TEMP%\python-%PYVER%-amd64.exe"
if exist "%PYIN%" goto :check_dl
echo   Downloading Python %PYVER% ...
curl.exe -L -f -s -S -o "%PYIN%" "%PYURL%" 2>nul
if not exist "%PYIN%" powershell -NoProfile -ExecutionPolicy Bypass -Command "try{Invoke-WebRequest -UseBasicParsing -Uri '%PYURL%' -OutFile '%PYIN%'}catch{exit 1}"
:check_dl
set "PYSZ=0"
for %%s in ("%PYIN%") do set "PYSZ=%%~zs"
if %PYSZ% lss 1000000 goto :dl_failed
goto :do_install

:dl_failed
del "%PYIN%" 2>nul
echo [ERROR] Could not download Python. Please install Python 3 manually from
echo         https://www.python.org/downloads/  then run this file again.
pause
exit /b 1

:do_install
echo   Installing Python %PYVER% (takes a minute) ...
"%PYIN%" /quiet InstallAllUsers=0 PrependPath=1 Include_launcher=0
echo   Waiting for Python ...
set "WAIT=0"
:wait_python
for /d %%d in ("%LOCALAPPDATA%\Programs\Python\Python3*") do (
  if exist "%%d\python.exe" (
    set "PYEXE=%%d\python.exe"
    goto :python_ready
  )
)
ping -n 2 127.0.0.1 >nul
set /a WAIT+=1
if %WAIT% lss 30 goto :wait_python
echo [ERROR] Python install did not complete. Please install Python 3 manually.
pause
exit /b 1

:python_ready
echo   Python: %PYEXE% %PYARGS%

rem ---------- 4) start the local server ----------
netstat -ano | findstr ":%PORT% " | findstr "LISTENING" >nul
if not errorlevel 1 goto :open_browser
echo   Starting local server on port %PORT% ...
start "NvCheckList Server (port %PORT%)" /d "%APPDIR%" /min cmd /c ""%PYEXE%" %PYARGS% server.py %PORT%"
set "WAIT=0"
:wait_server
ping -n 2 127.0.0.1 >nul
set /a WAIT+=1
netstat -ano | findstr ":%PORT% " | findstr "LISTENING" >nul
if not errorlevel 1 goto :server_ready
if %WAIT% geq 15 goto :server_failed
echo   Waiting for server ... (%WAIT%/15)
goto :wait_server

:server_failed
echo.
echo [ERROR] Server did not start within 15 seconds.
echo         The minimized "NvCheckList Server" window may show the reason.
pause
exit /b 1

:server_ready
echo   Server is ready.

:open_browser
echo   URL: %APP_URL%
echo ============================================================
set "BROWSER="
if exist "%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe" (
  set "BROWSER=%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
  goto :launch
)
if exist "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe" (
  set "BROWSER=%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
  goto :launch
)
if exist "%ProgramFiles%\Google\Chrome\Application\chrome.exe" (
  set "BROWSER=%ProgramFiles%\Google\Chrome\Application\chrome.exe"
  goto :launch
)
if exist "%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe" (
  set "BROWSER=%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe"
  goto :launch
)
if exist "%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe" (
  set "BROWSER=%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe"
  goto :launch
)
echo [WARN] Edge/Chrome not found, using the default browser.
start "" "%APP_URL%"
goto :done

:launch
echo   Browser: %BROWSER%
start "" "%BROWSER%" --app="%APP_URL%" --window-size=1100,780

:done
echo.
echo  Done. The server runs in a minimized window; close it to stop.
echo  This window will close in 5 seconds.
ping -n 6 127.0.0.1 >nul
exit /b 0

__NV_PAYLOAD_BEGIN__
'@

# normalize header to CRLF
$header = ($header -replace "`r`n", "`n") -replace "`n", "`r`n"
$header = $header.Replace('__NVVER__', $ver)

# payload lines -> CRLF
$payload = ($wrapped.ToString() -replace "`r`n", "`n") -replace "`n", "`r`n"

$all = $header + $payload
[System.IO.File]::WriteAllText($out, $all, [System.Text.Encoding]::ASCII)

$size = [math]::Round((Get-Item $out).Length / 1KB, 1)
Write-Host ''
Write-Host ('Built: ' + $out)
Write-Host ('Size : ' + $size + ' KB')
Write-Host '============================================================'
