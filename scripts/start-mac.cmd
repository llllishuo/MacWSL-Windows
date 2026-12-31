@echo off
rem MacWSL - start the macOS VM (headless by default) and wait until SSH is up.
rem   start-mac.cmd        headless
rem   start-mac.cmd gui    QEMU window (needs a signed-in desktop; GUI is optional)
setlocal
set "HERE=%~dp0"
if /i "%~1"=="gui" (
  call "%HERE%..\bin\mac.cmd" gui
) else (
  call "%HERE%..\bin\mac.cmd" up
)
exit /b %errorlevel%
