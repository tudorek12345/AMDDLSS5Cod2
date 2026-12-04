@echo off
set "COD2_VSROOT="
set "COD2_VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if exist "%COD2_VSWHERE%" (
    for /f "usebackq tokens=*" %%I in (`"%COD2_VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "COD2_VSROOT=%%I"
)
if not defined COD2_VSROOT (
    echo Install the Visual Studio C++ x86/x64 build tools and Windows SDK.
    exit /b 1
)
call "%COD2_VSROOT%\VC\Auxiliary\Build\vcvarsall.bat" %1 >nul
exit /b %errorlevel%
