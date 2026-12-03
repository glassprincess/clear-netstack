@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Clear-NetStack.ps1" %*
