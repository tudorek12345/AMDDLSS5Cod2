@echo off
setlocal
pushd "%~dp0"
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars32.bat" >nul
if errorlevel 1 exit /b 1
if not exist out mkdir out
set "COD2_HOOK=dependencies\minhook-1.3.4"
cl /nologo /O2 /MT /c /Foout\ "%COD2_HOOK%\src\buffer.c" "%COD2_HOOK%\src\hook.c" "%COD2_HOOK%\src\trampoline.c" "%COD2_HOOK%\src\hde\hde32.c"
if errorlevel 1 exit /b 1
cl /nologo /W4 /O2 /MT /EHsc /LD /I"%COD2_HOOK%\include" /Foout\bridge.obj bridge.cpp out\buffer.obj out\hook.obj out\trampoline.obj out\hde32.obj /link /DEF:bridge.def /OUT:out\d3d9.dll /IMPLIB:out\d3d9.lib /DYNAMICBASE /NXCOMPAT
exit /b %errorlevel%
