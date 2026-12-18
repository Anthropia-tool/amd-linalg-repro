// Follow-up cases. Compile with -T cs_6_10 -HV 2021 -enable-16bit-types -O3 -D GROUPE=<threads per group>
// (ToutF16Actifs: also -D ACTIFS=<n>; ToutF16Plage: also -D BAS=<first> -D ACTIFS=<end> -D ECRIT=<writer>).
// Run with: repro.exe <file.cso> f16
#include <dx/linalg.h>
using namespace dx::linalg;
typedef Matrix<ComponentType::F16, 16, 16, MatrixUse::A, MatrixScope::Thread> M16;
ByteAddressBuffer matrice : register(t9);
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
// F16 matrix, F32 result, MulOptimal layout (data not converted: only pipeline creation is meaningful).
[numthreads(GROUPE, 1, 1)]
void F32MulOptimal(uint3 id : SV_DispatchThreadID)
{
    M16 W = M16::Load<MatrixLayout::MulOptimal>(matrice, 0, 0);
    vector<float, 16> r = Multiply<float>(W, entree());
    if (id.x == 0) ecrire(r);
}
// F16 matrix, F32 result, ColMajor layout (only pipeline creation is meaningful).
[numthreads(GROUPE, 1, 1)]
void F32ColMajor(uint3 id : SV_DispatchThreadID)
{
    M16 W = M16::Load<MatrixLayout::ColMajor>(matrice, 0, 32);
    vector<float, 16> r = Multiply<float>(W, entree());
    if (id.x == 0) ecrire(r);
}
// All-F16, every thread of the group computes, thread 0 writes.
[numthreads(GROUPE, 1, 1)]
void ToutF16(uint3 id : SV_DispatchThreadID)
{
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    vector<float, 16> r = (vector<float, 16>)MultiplyAdd<half>(W, entree(), b);
    if (id.x == 0) ecrire(r);
}
// All-F16, group of GROUPE threads but only thread 0 computes (early return of the others).
[numthreads(GROUPE, 1, 1)]
void ToutF16UnSeul(uint3 id : SV_DispatchThreadID)
{
    if (id.x != 0) return;
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    ecrire((vector<float, 16>)MultiplyAdd<half>(W, entree(), b));
}
// All-F16, group of GROUPE threads, only threads id.x < ACTIFS compute (the others return early); thread 0 writes.
[numthreads(GROUPE, 1, 1)]
void ToutF16Actifs(uint3 id : SV_DispatchThreadID)
{
    if (id.x >= ACTIFS) return;
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    vector<float, 16> r = (vector<float, 16>)MultiplyAdd<half>(W, entree(), b);
    if (id.x == 0) ecrire(r);
}
// All-F16, group of GROUPE threads, only threads BAS <= id.x < ACTIFS compute; thread ECRIT writes.
[numthreads(GROUPE, 1, 1)]
void ToutF16Plage(uint3 id : SV_DispatchThreadID)
{
    if (id.x < BAS || id.x >= ACTIFS) return;
    M16 W = M16::Load<MatrixLayout::RowMajor>(matrice, 0, 32);
    vector<half, 16> b = 1.0;
    vector<float, 16> r = (vector<float, 16>)MultiplyAdd<half>(W, entree(), b);
    if (id.x == ECRIT) ecrire(r);
}