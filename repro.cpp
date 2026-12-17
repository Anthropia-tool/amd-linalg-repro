// Minimal D3D12 repro for SM 6.10 LinAlg (thread-scope matrix-vector) issues on AMD RDNA4.
// Usage: repro.exe <shader.cso> <f16|f8>
//   Runs one precompiled compute shader (cs_6_10) on a fresh device, dispatches one group,
//   reads 16 floats from u0 and compares them with the CPU result (W * z + bias).
//   Matrix (t9, raw buffer): 16x16 integers in [-2, 2], F16 with 32-byte rows, or FP8 E4M3 with 16-byte rows.
//   Vector z[k] = k % 5 - 2 (built in the shader). Bias = 1.0 for MultiplyAdd entries, 0 for Multiply.
// Each case should run in its own process: a failing case can remove the device.
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_6.h>
#include <wrl/client.h>
#include <DirectXPackedVector.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>
#include <fstream>
#include <iterator>
using Microsoft::WRL::ComPtr;

extern "C" {
__declspec(dllexport) extern const UINT D3D12SDKVersion = 621; // Agility SDK 1.621.0
__declspec(dllexport) extern const char *D3D12SDKPath   = ".\\";
}

#define CHECK(x)                                                                                   \
    do {                                                                                           \
        HRESULT hr_ = (x);                                                                         \
        if (FAILED(hr_)) {                                                                         \
            std::printf("FAILED 0x%08X at line %d: %s\n", (unsigned)hr_, __LINE__, #x);            \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

static ComPtr<ID3D12Resource> buffer(ID3D12Device *dev, UINT64 size, D3D12_HEAP_TYPE heap, D3D12_RESOURCE_STATES state,
    D3D12_RESOURCE_FLAGS flags = D3D12_RESOURCE_FLAG_NONE)
{
    D3D12_HEAP_PROPERTIES hp{heap};
    D3D12_RESOURCE_DESC   d{};
    d.Dimension        = D3D12_RESOURCE_DIMENSION_BUFFER;
    d.Width            = size;
    d.Height           = 1;
    d.DepthOrArraySize = 1;
    d.MipLevels        = 1;
    d.SampleDesc.Count = 1;
    d.Layout           = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    d.Flags            = flags;
    ComPtr<ID3D12Resource> r;
    dev->CreateCommittedResource(&hp, D3D12_HEAP_FLAG_NONE, &d, state, nullptr, IID_PPV_ARGS(&r));
    return r;
}

int main(int argc, char **argv)
{
    if (argc < 3) {
        std::printf("usage: repro.exe <shader.cso> <f16|f8>\n");
        return 2;
    }
    std::string cso = argv[1], kind = argv[2];
    bool const  f8   = kind == "f8";
    std::ifstream in(cso, std::ios::binary);
    std::vector<char> code((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (code.empty()) {
        std::printf("cannot read %s\n", cso.c_str());
        return 2;
    }
    float const bias = (cso.find("ResultatF32.") != std::string::npos) ? 0.0f : 1.0f; // Multiply without bias

    // Device on the first hardware adapter.
    ComPtr<IDXGIFactory6> fac;
    CHECK(CreateDXGIFactory2(0, IID_PPV_ARGS(&fac)));
    ComPtr<IDXGIAdapter1> ad;
    CHECK(fac->EnumAdapterByGpuPreference(0, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IID_PPV_ARGS(&ad)));
    DXGI_ADAPTER_DESC1 ades{};
    ad->GetDesc1(&ades);
    LARGE_INTEGER umd{};
    ad->CheckInterfaceSupport(__uuidof(IDXGIDevice), &umd);
    ComPtr<ID3D12Device> dev;
    CHECK(D3D12CreateDevice(ad.Get(), D3D_FEATURE_LEVEL_12_0, IID_PPV_ARGS(&dev)));
    D3D12_FEATURE_DATA_SHADER_MODEL sm{(D3D_SHADER_MODEL)0x6a}; // SM 6.10 (constant missing from older Windows SDK headers)
    dev->CheckFeatureSupport(D3D12_FEATURE_SHADER_MODEL, &sm, sizeof sm);
    std::printf("Adapter: %ls (device 0x%04X), driver %u.%u.%u.%u, highest SM 0x%X\n", ades.Description, ades.DeviceId,
        HIWORD(umd.HighPart), LOWORD(umd.HighPart), HIWORD(umd.LowPart), LOWORD(umd.LowPart), (unsigned)sm.HighestShaderModel);

    // Root signature: root SRV t9 (raw matrix buffer), root UAV u0 (16 floats).
    D3D12_ROOT_PARAMETER p[2]{};
    p[0].ParameterType             = D3D12_ROOT_PARAMETER_TYPE_SRV;
    p[0].Descriptor.ShaderRegister = 9;
    p[1].ParameterType             = D3D12_ROOT_PARAMETER_TYPE_UAV;
    p[1].Descriptor.ShaderRegister = 0;
    D3D12_ROOT_SIGNATURE_DESC rsd{2, p, 0, nullptr, D3D12_ROOT_SIGNATURE_FLAG_NONE};
    ComPtr<ID3DBlob>          blob, err;
    CHECK(D3D12SerializeRootSignature(&rsd, D3D_ROOT_SIGNATURE_VERSION_1, &blob, &err));
    ComPtr<ID3D12RootSignature> rs;
    CHECK(dev->CreateRootSignature(0, blob->GetBufferPointer(), blob->GetBufferSize(), IID_PPV_ARGS(&rs)));

    D3D12_COMPUTE_PIPELINE_STATE_DESC pd{};
    pd.pRootSignature     = rs.Get();
    pd.CS.pShaderBytecode = code.data();
    pd.CS.BytecodeLength  = code.size();
    ComPtr<ID3D12PipelineState> pso;
    HRESULT hr      = dev->CreateComputePipelineState(&pd, IID_PPV_ARGS(&pso));
    HRESULT removed = dev->GetDeviceRemovedReason();
    std::printf("%s: CreateComputePipelineState 0x%08X, GetDeviceRemovedReason 0x%08X\n", cso.c_str(), (unsigned)hr, (unsigned)removed);
    if (FAILED(hr) || removed != S_OK) return 1;

    // Matrix data (same generator as the original test).
    uint32_t              seed = 7531;
    float                 W[256];
    std::vector<uint8_t>  bytes;
    std::vector<uint16_t> halfs;
    if (f8) bytes.assign(256, 0); else halfs.assign(256, 0);
    for (int i = 0; i < 256; ++i) {
        seed = 1664525u * seed + 1013904223u;
        W[i] = (float)((int)((seed >> 12) % 5) - 2);
        int v = (int)W[i];
        if (f8) bytes[i] = v == 0 ? 0 : (uint8_t)((v < 0 ? 0x80 : 0) | (std::abs(v) == 1 ? 0x38 : 0x40));
        else halfs[i] = DirectX::PackedVector::XMConvertFloatToHalf(W[i]);
    }
    UINT64 const msize = 512;
    auto up  = buffer(dev.Get(), msize, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
    void *map = nullptr;
    CHECK(up->Map(0, nullptr, &map));
    std::memset(map, 0, msize);
    if (f8) std::memcpy(map, bytes.data(), 256); else std::memcpy(map, halfs.data(), 512);
    up->Unmap(0, nullptr);
    auto out = buffer(dev.Get(), 64, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS);
    auto rb  = buffer(dev.Get(), 64, D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);

    ComPtr<ID3D12CommandQueue>        q;
    ComPtr<ID3D12CommandAllocator>    al;
    ComPtr<ID3D12GraphicsCommandList> cl;
    D3D12_COMMAND_QUEUE_DESC          qd{D3D12_COMMAND_LIST_TYPE_DIRECT};
    CHECK(dev->CreateCommandQueue(&qd, IID_PPV_ARGS(&q)));
    CHECK(dev->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, IID_PPV_ARGS(&al)));
    CHECK(dev->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, al.Get(), pso.Get(), IID_PPV_ARGS(&cl)));
    cl->SetComputeRootSignature(rs.Get());
    cl->SetComputeRootShaderResourceView(0, up->GetGPUVirtualAddress());
    cl->SetComputeRootUnorderedAccessView(1, out->GetGPUVirtualAddress());
    cl->Dispatch(1, 1, 1);
    D3D12_RESOURCE_BARRIER b{};
    b.Type                   = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
    b.Transition.pResource   = out.Get();
    b.Transition.StateBefore = D3D12_RESOURCE_STATE_UNORDERED_ACCESS;
    b.Transition.StateAfter  = D3D12_RESOURCE_STATE_COPY_SOURCE;
    b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
    cl->ResourceBarrier(1, &b);
    cl->CopyBufferRegion(rb.Get(), 0, out.Get(), 0, 64);
    CHECK(cl->Close());
    ID3D12CommandList *lists[] = {cl.Get()};
    q->ExecuteCommandLists(1, lists);
    ComPtr<ID3D12Fence> fe;
    CHECK(dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fe)));
    CHECK(q->Signal(fe.Get(), 1));
    HANDLE ev = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    CHECK(fe->SetEventOnCompletion(1, ev));
    WaitForSingleObject(ev, 10000);
    removed = dev->GetDeviceRemovedReason();
    if (removed != S_OK) {
        std::printf("device removed after dispatch: 0x%08X\n", (unsigned)removed);
        return 1;
    }
    float *r = nullptr;
    CHECK(rb->Map(0, nullptr, (void **)&r));
    int  wrong = 0;
    std::printf("GPU/expected:");
    for (int i = 0; i < 16; ++i) {
        float e = bias;
        for (int k = 0; k < 16; ++k) e += W[16 * i + k] * (float)(k % 5 - 2);
        if (r[i] != e) ++wrong;
        std::printf(" %g/%g", (double)r[i], (double)e);
    }
    std::printf("\nwrong values: %d of 16\n", wrong);
    rb->Unmap(0, nullptr);
    return wrong ? 1 : 0;
}
