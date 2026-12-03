@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText('%~dp0Clear-NetStack.ps1', [Text.Encoding]::UTF8))) %*"
