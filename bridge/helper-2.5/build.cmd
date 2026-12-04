@echo off
setlocal
if "%~1"=="" (
    echo Supply the original AMDLSS5 2.5.0 x64 helper file as the first argument.
    exit /b 2
)
set "STOCK_HELPER=%~f1"
set "HELPER_SRC=%~dp0"
set "HELPER_OUT=%~dp0..\out\helper-2.5"
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
if errorlevel 1 exit /b 1
if not exist "%HELPER_OUT%" mkdir "%HELPER_OUT%"
pushd "%HELPER_OUT%"
if errorlevel 1 exit /b 1
ml64 /nologo /c /Foframe-gap.obj "%HELPER_SRC%frame-gap.asm"
if errorlevel 1 exit /b 1
ml64 /nologo /c /Foframe-gap-check.obj "%HELPER_SRC%frame-gap-check.asm"
if errorlevel 1 exit /b 1
cl /nologo /W4 /O2 /MT /EHsc "%HELPER_SRC%frame-gap-check.cpp" frame-gap-check.obj frame-gap.obj /Foframe-gap-cases.obj /Feframe-gap-check.exe
if errorlevel 1 exit /b 1
frame-gap-check.exe
if errorlevel 1 exit /b 1
python "%HELPER_SRC%build-frame-gap.py" "%STOCK_HELPER%" frame-gap.obj amdlss5_ponte64.exe
exit /b %errorlevel%
