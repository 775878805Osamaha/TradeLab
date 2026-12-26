@echo off
setlocal
rem Windows; no additional application is installed on the phone.
pushd "%~dp0" || exit /b 2
set "PYTHONPATH=%~dp0host\quant_lab"
set "PYTHONNOUSERSITE=1"
where py >nul 2>&1
if errorlevel 1 (
    python -m runtime_probe.android_stage22_usb %*
) else (
    py -3 -m runtime_probe.android_stage22_usb %*
)
set "CODE=%ERRORLEVEL%"
popd
exit /b %CODE%
