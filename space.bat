@echo off
setlocal
set ROOT=%~dp0
set MODE=%1
if "%MODE%"=="" set MODE=web

if /I "%MODE%"=="app" (
  start "" "%ROOT%bin\space_app.exe"
  exit /b 0
)

if /I "%MODE%"=="all" (
  start "Sovereign Space Server" /min "%ROOT%bin\sovereign_space.exe" 8765 "%ROOT%web_studio"
  start "" "%ROOT%bin\space_app.exe"
  exit /b 0
)

start "Sovereign Space Server" /min "%ROOT%bin\sovereign_space.exe" 8765 "%ROOT%web_studio"
timeout /t 1 /nobreak >nul
start "" "http://127.0.0.1:8765/"
endlocal
