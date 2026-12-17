// F16 matrix cases. Compile: dxc -T cs_6_10 -E <entry> -HV 2021 -enable-16bit-types -O3 shaders_f16.hlsl
#include <dx/linalg.h>
using namespace dx::linalg;
typedef Matrix<ComponentType::F16, 16, 16, MatrixUse::A, MatrixScope::Thread> M16;
ByteAddressBuffer matrice : register(t9);          // 16x16 F16, row-major, 32-byte rows
RWStructuredBuffer<float4> sortie : register(u0);

vector<half, 16> entree()
{
    vector<half, 16> z;
    [unroll] for (uint k = 0; k < 16; k++) z[k] = (half)((float)(k % 5) - 2.0);
    return z;
}
void ecrire(vector<float, 16> r)
{
    [unroll] for (uint i = 0; i < 4; i++) sortie[i] = float4(r[4 * i], r[4 * i + 1], r[4 * i + 2], r[4 * i + 3]);
}

// Bug 1: F16 matrix x F16 vector -> F32 (no bias). Driver compiler fails (llvm.amdgcn.fdot2), device removed.
[numthreads(1, 1, 1)]
void ResultatF32()
{
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    ecrire(Multiply<float>(W, entree()));
}

// Bug 1 (with F32 bias): same failure.
[numthreads(1, 1, 1)]
void ResultatF32Biais()
{
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<float, 16> b = 1.0;
    ecrire(MultiplyAdd<float>(W, entree(), b));
}

// Bug 2: all-F16 with a 1-thread group: wrong values / NaN.
[numthreads(1, 1, 1)]
void ToutF16()
{
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    ecrire((vector<float, 16>)MultiplyAdd<half>(W, entree(), b));
}

// Control for bug 2: identical code with a 64-thread group, thread 0 writes: exact.
[numthreads(64, 1, 1)]
void ToutF16Groupe64(uint3 id : SV_DispatchThreadID)
{
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    vector<float, 16> r = (vector<float, 16>)MultiplyAdd<half>(W, entree(), b);
    if (id.x == 0) ecrire(r);
}
