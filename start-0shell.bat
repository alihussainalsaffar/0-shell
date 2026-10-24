@echo off
rem ---------------------------------------------------------------------------
rem  0-shell launcher - double-click to open the control panel.
rem  Setup (dependencies, .env), build and run inside WSL, 0-shell and real bash
rem  side by side, tests / clippy / fmt / automatic audit, presenter mode for
rem  the auditor, git, and the Bahraini explanation video by chapter.
rem  The menu logic lives in tools\0shell-menu.ps1.
rem ---------------------------------------------------------------------------
title 0-shell Control Panel
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\0shell-menu.ps1" %*
if errorlevel 1 pause
