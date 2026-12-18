Notes: why MiniDXNN is not affected by the incomplete-block slowdown
=====================================================================

Context: performance_notes.md (section 5) shows that, on RX 9060 XT with driver 26.20.12.04,
LinAlg Thread scope becomes 1.7x to 2.7x slower as soon as one lane of a 32-lane block is inactive.
AMD's own MLP library, MiniDXNN, uses Thread scope. These notes explain, from reading its public
source code, why it should not hit that slowdown. Nothing here was measured; it is a code reading.

Source read: MiniDXNN public repository, commit 8d1899f (2026-07-10).

1) Every kernel uses 32-thread groups
   example/*/example.cpp: numThreadsX = 32 (inference and training).
   Weight matrices: dx::linalg::MatrixScope::Thread (include/minidxnn/hlsl/mlp.hlsl).

2) Inference: all blocks are full
   example/01_texture_inference/example.cpp:357
     threadGroupSize = numTasks / kNumThreadsX;   (no rounding up)
   The only early return is a bounds check (numTasks <= threadId). With a texture whose pixel count
   is a multiple of 32, every 32-lane block is fully active.

3) Training: at most one incomplete block per batch
   example/02_texture_training/example.cpp:519
     threadGroupSize = align(currentBatchSize, 32) / 32;
   Only the last group of a batch can be partial. With the example batch size of 50000,
   that is 1 incomplete block out of 1563: negligible.

4) A collective workaround is already used for gradient sums
   include/minidxnn/hlsl/mlp.hlsl, vectorAccWaveReduced: bias gradients are summed across the wave
   with WaveActiveSum, then written by one lane. The comment at line 1068 says per-thread atomics
   "serialize badly". This is the same kind of fix as "let all lanes of the block work".

5) Open point
   The backward pass uses the Thread-scope operations that Evolve reports as very slow on RDNA4
   (outer-product accumulate, transposed multiply). MiniDXNN publishes no timings, so whether
   it suffers from this is unknown.

Conclusion: MiniDXNN avoids the slowdown because of its workload shape (dense texture decoding,
full 32-lane blocks), not because the slowdown does not exist. A workload with naturally inactive
lanes, such as NRC queries from rays, does not have that shape.
