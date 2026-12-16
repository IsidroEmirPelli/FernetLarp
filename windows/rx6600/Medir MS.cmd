@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch-prueba.ps1" -SeriesS -MeasureGpu
if errorlevel 1 pause
