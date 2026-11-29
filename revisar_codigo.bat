@echo off
cd /d "%~dp0"
echo Revisando el codigo, espera unos minutos...
call C:\flutter\bin\flutter.bat pub get > _analisis.txt 2>&1
call C:\flutter\bin\flutter.bat analyze --no-fatal-infos --no-fatal-warnings >> _analisis.txt 2>&1
echo FIN>> _analisis.txt
echo Listo. Avisale a Claude.
timeout /t 10
