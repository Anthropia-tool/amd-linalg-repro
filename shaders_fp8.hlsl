// FP8 (F8_E4M3FN) cases: the five combinations the driver reports as supported.
// 64-thread groups, thread 0 writes (avoids bug 2). Same matrix and vector as shaders_f16.hlsl.
//   F8 matrix: t9, 16-byte rows. F16 matrix: t9, 32-byte rows. F8 vector: 16 values packed 4 per uint.
// Compile: dxc -T cs_6_10 -E <entry> -HV 2021 -enable-16bit-types -O3 shaders_fp8.hlsl
// Result on RX 9060 XT / 26.20.12.04: only V8_M16_R32 fails (F16 matrix + F32 result, same fdot2 error as bug 1).
#include <dx/linalg.h>
using namespace dx::linalg;
typedef Matrix<ComponentType::F8_E4M3FN, 16, 16, MatrixUse::A, MatrixScope::Thread> M16F8;
typedef Matrix<ComponentType::F16, 16, 16, MatrixUse::A, MatrixScope::Thread>       M16F16;
ByteAddressBuffer matrice : register(t9);
RWStructuredBuffer<float4> sortie : register(u0);

vector<half, 16> entreeF16()
{
    vector<half, 16> z;
    [unroll] for (uint k = 0; k < 16; k++) z[k] = (half)((float)(k % 5) - 2.0);
    return z;
}
// FP8 E4M3: 0 -> 0x00, 1 -> 0x38, 2 -> 0x40, -1 -> 0xB8, -2 -> 0xC0.
uint octetF8(int v) { return v == 0 ? 0u : ((v < 0 ? 0x80u : 0u) | (abs(v) == 1 ? 0x38u : 0x40u)); }
vector<uint, 4> entreeF8()
{
    vector<uint, 4> p;
    [unroll] for (uint i = 0; i < 4; i++) {
        uint m = 0;
        [unroll] for (uint j = 0; j < 4; j++) m |= octetF8((int)((4 * i + j) % 5) - 2) << (8 * j);
        p[i] = m;
    }
    return p;
}
void ecrire(uint t, vector<float, 16> r)
{
    if (t != 0) return;
    [unroll] for (uint i = 0; i < 4; i++) sortie[i] = float4(r[4 * i], r[4 * i + 1], r[4 * i + 2], r[4 * i + 3]);
}

// 1) vector F16, matrix F8, result (and bias) F32: OK
[numthreads(64, 1, 1)]
void V16_M8_R32(uint t : SV_GroupThreadID)
{
    M16F8 W = M16F8::Load<MatrixLayout::RowMajor>(matrice, 0, 16);
    vector<float, 16> b = 1.0;
    ecrire(t, MultiplyAdd<float>(W, entreeF16(), b));
}
// 2) vector F16, matrix F8, result (and bias) F16: OK
[numthreads(64, 1, 1)]
void V16_M8_R16(uint t : SV_GroupThreadID)
{
    M16F8 W = M16F8::Load<MatrixLayout::RowMajor>(matrice, 0, 16);
    vector<half, 16> b = 1.0;
    ecrire(t, (vector<float, 16>)MultiplyAdd<half>(W, entreeF16(), b));
}
// 3) vector F8, matrix F16, result (and bias) F32: FAILS (fdot2)
[numthreads(64, 1, 1)]
void V8_M16_R32(uint t : SV_GroupThreadID)
{
    M16F16 W = M16F16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<float, 16> b = 1.0;
    ecrire(t, MultiplyAdd<float>(W, MakeInterpretedVector<ComponentType::F8_E4M3FN>(entreeF8()), b));
}
// 4) vector F8, matrix F16, result (and bias) F16: OK
[numthreads(64, 1, 1)]
void V8_M16_R16(uint t : SV_GroupThreadID)
{
    M16F16 W = M16F16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    ecrire(t, (vector<float, 16>)MultiplyAdd<half>(W, MakeInterpretedVector<ComponentType::F8_E4M3FN>(entreeF8()), b));
}
// 5) vector F8, matrix F8, result (and bias) F16: OK
[numthreads(64, 1, 1)]
void V8_M8_R16(uint t : SV_GroupThreadID)
{
    M16F8 W = M16F8::Load<MatrixLayout::RowMajor>(matrice, 0, 16);
    vector<half, 16> b = 1.0;
    ecrire(t, (vector<float, 16>)MultiplyAdd<half>(W, MakeInterpretedVector<ComponentType::F8_E4M3FN>(entreeF8()), b));
}
