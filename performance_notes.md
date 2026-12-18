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

5) Follow-up: Thread scope is slow when a 32-lane block is incomplete
---------------------------------------------------------------------
Same synthetic MLP (section 1), same system. Some lanes return early before the network
(pattern by SV_GroupIndex in 64-thread groups). Median ms, D3D12 FP32 / LinAlg Thread (F16).
(FP32 in this variant compiles slower than in section 1; compare FP32 only within this table.)

  pattern                                  L=32           L=64
  all lanes active                         1.06 / 0.35    7.69 / 0.65
  31 of 32 active (last lane of block off) 1.05 / 0.60    7.67 / 1.78
  16 of 32, alternating                    1.01 / 0.58    7.64 / 1.72
  16 of 32, contiguous                     1.01 / 0.57    7.58 / 1.69
  1 of 32                                  0.99 / 0.53    7.52 / 1.66
  first half of the image, full blocks     0.51 / 0.18    3.97 / 0.34

- All or nothing: a single missing lane in a 32-lane block makes Thread scope 1.7x slower at L=32
  and 2.7x slower at L=64. 31 active lanes or 1 active lane cost about the same.
- Not a "less work" effect: the same half of the work costs 0.18 ms with full blocks
  and 0.57 ms with incomplete blocks. FP32 does not change with incomplete blocks.
- Results stayed correct in all 34 cases of this shader (issue 2 depends on the shader shape).
- This may explain part of the gap with the Evolve figures: NRC queries naturally leave lanes inactive.
  Not verified: their network, GPU and VALU code differ.
- Practical workaround on this driver: let every lane of a 32-lane block run the network and
  discard unused results, instead of returning early.

6) Workarounds for the incomplete-block slowdown
------------------------------------------------
Same benchmark as section 5, 70 cases, all results correct, no device removal. LinAlg Thread F16, median ms (L=32 / L=64).

  active lanes per 32-lane block   early return    workaround 1: all lanes run   workaround 2: compact, 256-thread groups
  32 of 32                         0.34 / 0.66     0.35 / 0.65                   0.36 / 0.66
  31 of 32                         0.60 / 1.78     0.36 / 0.65                   0.36 / 0.66
  16 of 32                         0.58 / 1.70     0.35 / 0.65                   0.19 / 0.34
  1 of 32                          0.54 / 1.68     0.35 / 0.64                   0.09 / 0.15
  first half of the image          0.18 / 0.35     0.35 / 0.65                   0.19 / 0.35

- Workaround 1: no early return; inactive lanes run the network on a neutral input and discard the result.
  Simplest; fixed cost, it does not benefit from less work.
- Workaround 2: active lanes write their task index to groupshared memory, then the first lanes of the group
  process the compacted tasks in full 32-lane blocks (the last partial block uses workaround 1).
  Best in every case: 6x (L=32) and 11x (L=64) faster than early return with 1 active lane in 32;
  at most 5 % overhead when all lanes are active. Needs 256-thread groups; with 64-thread groups it gains
  almost nothing over workaround 1.
- Both remove the penalty: the slow path comes from the incomplete 32-lane block, not from the amount of math.
- Limitation: inputs are computed, not read from memory. In real rendering, compaction moves neighbouring
  pixels apart, which may cost some cache efficiency.
