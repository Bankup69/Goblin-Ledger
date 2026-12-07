@echo off
title Goblin Ledger Installer
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
if errorlevel 1 (
  echo.
  echo PowerShell itself would not run. Screenshot this window and send it to Claude.
  pause
)
