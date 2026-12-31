@echo off
rem MacWSL - shut the macOS VM down cleanly (guest runs: sudo shutdown -h now).
setlocal
call "%~dp0..\bin\mac.cmd" down
exit /b %errorlevel%
