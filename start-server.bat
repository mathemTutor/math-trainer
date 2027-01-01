@echo off
chcp 65001 >nul
title Тренажёр по математике — локальный сервер
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0serve.ps1" -Port 8000
pause
