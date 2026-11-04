@echo off
setlocal
:: ============================================================
::  remove-vcredist.bat
::  Removes every Microsoft Visual C++ Redistributable from
::  Windows 10 / Windows 11
::  Author: lorenzocaputodev
:: ============================================================

:: --- Administrator elevation ---
if "%~1"=="ELEVATED" goto :main

fltmc >nul 2>&1
if %errorlevel% EQU 0 goto :main

echo Requesting administrator privileges...
set "RV_SELF=%~f0"
powershell -NoProfile -Command "try { Start-Process -FilePath $env:RV_SELF -ArgumentList 'ELEVATED' -Verb RunAs -ErrorAction Stop } catch { exit 1 }" >nul 2>&1
if errorlevel 1 goto :elevation_failed
exit /B

:elevation_failed
echo.
echo ERROR: administrator privileges are required, but the request
echo was denied or could not be shown. Nothing has been changed.
echo.
pause
exit /B 1


:main
set "PS1=%~dp0remove-vcredist.ps1"
if not exist "%PS1%" goto :missing_ps1

:: --- Warning and confirmation ---
cls
echo ============================================================
echo    MICROSOFT VISUAL C++ REDISTRIBUTABLE REMOVER - Win 10/11
echo ============================================================
echo.
echo WARNING: this script uninstalls ALL the Microsoft Visual C++
echo Redistributable packages (2005 to v14, x86 and x64).
echo.
echo  - Games and applications that need them will not start
echo    until the runtimes are installed again: choose [R] to
echo    reinstall the latest v14 runtime right away.
echo  - Debug runtimes of Visual Studio are left alone.
echo  - A log and a CSV report are saved next to this script.
echo.
echo    [Y] Remove all the Visual C++ Redistributables
echo    [R] Remove all, then reinstall the latest v14 (winget)
echo    [D] Dry run: show what would be done, change nothing
echo    [N] Cancel
echo.
choice /C YRDN /N /M "Your choice: "
if errorlevel 4 goto :cancelled

set "PSARGS=-Force"
set "DRYRUN="
if errorlevel 3 (
    set "PSARGS=-DryRun"
    set "DRYRUN=1"
    goto :run
)
if errorlevel 2 set "PSARGS=-Force -Reinstall"

:run
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %PSARGS%
set "RC=%errorlevel%"

echo.
echo ============================================================
if "%RC%"=="0" goto :finished_ok
if "%RC%"=="1" goto :finished_warnings
goto :finished_error

:finished_ok
if defined DRYRUN goto :finished_dryrun
echo  Done! Restarting your PC is recommended.
echo ============================================================
goto :end

:finished_dryrun
echo  Dry run completed: nothing was changed.
echo  Run this script again and choose [Y] or [R] to proceed.
echo ============================================================
goto :end

:finished_warnings
echo  Completed WITH WARNINGS.
echo  Check the messages above and the log file.
echo ============================================================
goto :end

:finished_error
echo  The removal did not run (exit code %RC%).
echo  Check the messages above.
echo ============================================================
goto :end

:cancelled
echo.
echo Operation cancelled by the user.
set "RC=0"
goto :end

:missing_ps1
echo ERROR: remove-vcredist.ps1 not found next to this script.
echo Both files must be in the same folder. Nothing has been changed.
set "RC=1"
goto :end

:end
echo.
pause
exit /B %RC%
