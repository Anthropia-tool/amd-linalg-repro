@echo off
rem Builds repro.exe and compiles the shaders to .cso. Run from a "x64 Native Tools Command Prompt for VS".
rem Uses dxc.exe from this folder if present (DXC 1.10.2611), else dxc.exe on PATH.
setlocal
set "DXC=dxc"
if exist "%~dp0dxc.exe" set "DXC=%~dp0dxc.exe"
cl /nologo /EHsc /O2 /std:c++17 repro.cpp d3d12.lib dxgi.lib /Fe:repro.exe || exit /b 1
for %%e in (ResultatF32 ResultatF32Biais ToutF16 ToutF16Groupe64) do "%DXC%" -T cs_6_10 -E %%e -HV 2021 -enable-16bit-types -O3 shaders_f16.hlsl -Fo f16_%%e.cso -Fc f16_%%e.dxil.txt || exit /b 1
for %%e in (V16_M8_R32 V16_M8_R16 V8_M16_R32 V8_M16_R16 V8_M8_R16) do "%DXC%" -T cs_6_10 -E %%e -HV 2021 -enable-16bit-types -O3 shaders_fp8.hlsl -Fo fp8_%%e.cso -Fc fp8_%%e.dxil.txt || exit /b 1
echo Build OK.
