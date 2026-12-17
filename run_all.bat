@echo off
rem Runs every case in its own process (a failing case can remove the device).
for %%e in (ToutF16Groupe64 ToutF16 ResultatF32 ResultatF32Biais) do (
  echo ==== f16_%%e
  "%~dp0repro.exe" f16_%%e.cso f16
)
echo ==== fp8_V16_M8_R32
"%~dp0repro.exe" fp8_V16_M8_R32.cso f8
echo ==== fp8_V16_M8_R16
"%~dp0repro.exe" fp8_V16_M8_R16.cso f8
echo ==== fp8_V8_M16_R32
"%~dp0repro.exe" fp8_V8_M16_R32.cso f16
echo ==== fp8_V8_M16_R16
"%~dp0repro.exe" fp8_V8_M16_R16.cso f16
echo ==== fp8_V8_M8_R16
"%~dp0repro.exe" fp8_V8_M8_R16.cso f8
