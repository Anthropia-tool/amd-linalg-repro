SM 6.10 LinAlg (thread-scope matrix-vector) repro for AMD RDNA4
==================================================================

Tested on: Radeon RX 9060 XT (RDNA4, 0x7590), AMD Software 26.20.12.04 (driver 32.0.32012.4004),
Agility SDK 1.621.0, DXC 1.10.2611.19, Windows 11 (build 26300).

Two driver issues with the retail HLSL LinAlg Matrix API (dx/linalg.h, MatrixScope::Thread):

1. F16 matrix + F32 result -> driver shader compiler fails at CreateComputePipelineState
   ("Unsupported LLVM builtin llvm.amdgcn.fdot2"), returns 0x887A0005, device removed
   (GetDeviceRemovedReason 0x887A0020). The driver reports F16/F16/F32/F32 and F8/F16/F32/F32 as supported.
   It fails for both an F16 vector and an F8 vector. An F8 matrix with an F32 result works.
2. All-F16 MultiplyAdd returns wrong values (mostly NaN) unless one aligned block of 32 threads
   (threads 0-31 or 32-63 of the group) is fully active. With [numthreads(1,1,1)] it is always wrong; with
   [numthreads(64,1,1)] and all threads active it is exact; an early return of some threads can make it wrong
   again (see follow_up_results.txt). Thread-scope operations are allowed in divergent control flow.

The matrix (16x16) and the vector hold small integers in [-2, 2], so the exact result is known.

Files
-----
- shaders_f16.hlsl : F16 matrix cases (bug 1: ResultatF32, ResultatF32Biais; bug 2: ToutF16; control: ToutF16Groupe64)
- shaders_fp8.hlsl : the five F8_E4M3FN combinations reported as supported (64-thread groups)
- repro.cpp        : standalone D3D12 program, no framework. Root SRV t9 = raw matrix buffer, root UAV u0 = 16 floats.
                     Usage: repro.exe <shader.cso> <f16|f8>   (f8 = F8 matrix with 16-byte rows, f16 = F16 matrix with 32-byte rows)
- build.bat        : builds repro.exe and compiles every entry point to .cso (+ DXIL disassembly .dxil.txt).
                     Run from an "x64 Native Tools Command Prompt for VS". Needs DXC 1.10.2611 (dxc.exe in this folder or on PATH).
- shaders_pistes.hlsl : follow-up cases (matrix layouts for bug 1, active threads for bug 2), see follow_up_results.txt
- follow_up_results.txt : results of the follow-up cases
- performance_notes.md : timing notes (not a bug): Thread vs Wave scope, FP32 and Vulkan, compared with the Evolve figures
- minidxnn_notes.md : code reading (not measured): why AMD's MiniDXNN library does not hit the incomplete-block slowdown
- run_all.bat      : runs every case in its own process (bug 1 removes the device).
- output_rx9060xt.txt : output of run_all.bat on the system above.
- prebuilt/        : repro.exe, the .cso files, the DXIL disassembly, and D3D12Core.dll (Agility SDK 1.621.0, loaded
                     from the exe folder via D3D12SDKVersion = 621 / D3D12SDKPath = ".\"). Developer Mode is not needed.

Expected vs observed (run_all.bat)
----------------------------------
vector / matrix / result        group  result
F16 / F16 / F16  (ToutF16Groupe64)  64   OK, 16/16 exact
F16 / F16 / F16  (ToutF16)           1   16/16 wrong (NaN x12, 8 vs 3, -11 vs -13, NaN, 2 vs 4)
F16 / F16 / F32  (ResultatF32)       1   PSO creation fails, fdot2, device removed (also with group 64)
F16 / F16 / F32  + F32 bias          1   same
F16 / F8  / F32                     64   OK
F16 / F8  / F16                     64   OK
F8  / F16 / F32                     64   PSO creation fails, fdot2, device removed
F8  / F16 / F16                     64   OK
F8  / F8  / F16                     64   OK
