Performance notes: LinAlg Thread scope vs Wave scope on RX 9060 XT
====================================================================

Not a bug report. These are timing measurements made while testing the two issues described in README.md.
They are given as data points, next to the public Evolve figures for the RX 9070 XT.

System: Radeon RX 9060 XT (RDNA4, 0x7590), AMD Software 26.20.12.04 (driver 32.0.32012.4004),
Agility SDK 1.621.0, DXC 1.10.2611.19, Windows 11 (build 26300). Vulkan: same driver, VK_KHR_cooperative_matrix.

All timings: GPU timestamps, median of 50 passes after 100 warm-up passes, 1920x1080 = 2,073,600 evaluations,
one network evaluation per pixel, compute shader, 64-thread groups (all threads active, so issue 2 does not apply).
Thread scope uses all-F16 (the only combination that works for an F16 matrix on this driver, see issue 1).

1) Synthetic MLP, network only
------------------------------
Network 16 -> L -> L -> 16 (ReLU), random weights (fixed seed). Inputs computed from the pixel index
(no texture reads), one value written per pixel. Correctness checked against a CPU FP32 reference
(first 4096 pixels): FP32 exact, F16 paths within 0.1-0.6 % of a typical value.

  Time in ms (median)
  L     D3D12 FP32   D3D12 LinAlg Thread (F16)   D3D12 LinAlg Wave   Vulkan FP32   Vulkan coopmat (32)
  16    0.32         0.22                        0.73                0.32          0.73
  32    0.84         0.35                        2.27                0.72          2.09
  64    2.29         0.65                        6.68                4.13          4.78
  128   41.5         1.79                        20.7                46.0          10.0

- Thread scope is the fastest path at every width: 1.4x faster than FP32 at L=16, 3.5x at L=64, 23x at L=128.
  Its cost grows roughly like the number of multiply-adds (about 3x when L doubles).

2) Small texture decoder (9 -> 16 -> 16 -> 7), inside a texture filtering pass
------------------------------------------------------------------------------
  Time in ms (median), whole pass including texture reads
  path                               Thread (LinAlg F16)   Wave (LinAlg)
  one decode per pixel, BC1 latents  0.87                  1.05
  one decode per pixel, RGBA8        1.13                  1.17
  four decodes per pixel, BC1        0.70                  2.90
  (same pass without any network: 0.80 ms)

- Both scopes give correct results (mean deviation 0.0005 from FP32).
- Wave scope also accepts F16 matrix -> F32 result, which crashes in Thread scope (issue 1).

3) Caveat: how our Wave-scope versions are written
--------------------------------------------------
Our Wave and coopmat versions are straightforward, not tuned: the 32 lanes of a wave store their
input vectors as a 32x16 matrix in groupshared memory, each layer becomes 16x16x16 tiles, and
weights are reloaded for each tile. A tuned version (weights kept in registers, more rows per wave)
would be faster. So these numbers do NOT show that Thread scope beats Wave scope in general;
they show that, on this driver, Thread scope is fast for "one small network per pixel" inference.

4) Comparison with the Evolve figures (RX 9070 XT, same driver 26.20.12.04)
---------------------------------------------------------------------------
Evolve (Traverse Research) NRC MLP inference per frame: VALU 1.546 ms, Thread 1.377 ms,
ThreadGroup n/a, Wave 0.379 ms. There, Thread scope gives only ~1.1x over VALU and Wave scope is 3.6x faster than Thread.

Our measurements point the other way: Thread scope is 1.4x to 23x faster than FP32 and ahead of our Wave versions.
Possible reasons, not verified:
- Evolve's Wave path is tuned, ours is not (most likely).
- Different network shape, batch layout, or inputs.
- Issue 2 suggests that the driver groups the lanes of an aligned 32-thread block for Thread-scope
  operations. Our benchmarks always keep full 64-thread groups active, which may be the case this
  grouping handles best. A workload with partial waves (divergence, early returns) could behave
  differently, both in speed and, per issue 2, in correctness.
