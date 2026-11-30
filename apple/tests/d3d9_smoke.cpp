// D3D9 -> DXVK -> MoltenVK -> Metal smoke test (macOS/iOS bring-up): an SDL window, Direct3DCreate9, CreateDevice on
// the window, then frames that clear, draw a vertex-coloured triangle through a vs_2_0/ps_2_0 shader pair (DXVK's
// DXSO -> SPIR-V -> MoltenVK -> MSL path, the one the game's shaders take) and read the back buffer back to check the
// pixels. Exit code 0 only when every step worked and the centre pixel has the triangle's colour.
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <d3d9.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

int Fail(const char* what, HRESULT hr) {
    std::fprintf(stderr, "FAIL: %s (hr=0x%08lx)\n", what, static_cast<unsigned long>(hr));
    return 1;
}

// vs_2_0:  dcl_position v0; dcl_color v1; mov oPos, v0; mov oD0, v1
const DWORD kVs[] = {0xfffe0200, 0x0200001f, 0x80000000, 0x900f0000, 0x0200001f, 0x8000000a, 0x900f0001,
                     0x02000001, 0xc00f0000, 0x90e40000, 0x02000001, 0xd00f0000, 0x90e40001, 0x0000ffff};
// ps_2_0:  dcl v0; mov oC0, v0
const DWORD kPs[] = {0xffff0200, 0x0200001f, 0x80000000, 0x900f0000, 0x02000001, 0x800f0800, 0x90e40000, 0x0000ffff};

struct Vertex {
    float x, y, z, w;
    D3DCOLOR color;
};

}  // namespace

int main(int argc, char** argv) {
    const int frames = argc > 1 ? std::atoi(argv[1]) : 120;
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) return Fail(SDL_GetError(), 0);
    SDL_Window* window = SDL_CreateWindow("d3d9 smoke", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 1280, 720,
                                          SDL_WINDOW_VULKAN | SDL_WINDOW_ALLOW_HIGHDPI);
    if (!window) return Fail(SDL_GetError(), 0);
    // DXVK takes the Vulkan entry point SDL already loaded (MoltenVK), the same way the game host does on Apple.
    char gipa[32];
    std::snprintf(gipa, sizeof gipa, "%llx", (unsigned long long)(uintptr_t)SDL_Vulkan_GetVkGetInstanceProcAddr());
    setenv("DXVK_VK_GIPA", gipa, 1);
    setenv("DXVK_WSI_DRIVER", "SDL2", 0);  // as main.cpp does

    IDirect3D9* d3d = Direct3DCreate9(D3D_SDK_VERSION);
    if (!d3d) return Fail("Direct3DCreate9", 0);
    D3DADAPTER_IDENTIFIER9 id{};
    d3d->GetAdapterIdentifier(0, 0, &id);
    std::printf("adapter: %s (vendor %04lx device %04lx)\n", id.Description, (unsigned long)id.VendorId,
                (unsigned long)id.DeviceId);
    D3DCAPS9 caps{};
    d3d->GetDeviceCaps(0, D3DDEVTYPE_HAL, &caps);
    std::printf("caps: vs %lx ps %lx, max texture %lux%lu\n", (unsigned long)caps.VertexShaderVersion,
                (unsigned long)caps.PixelShaderVersion, (unsigned long)caps.MaxTextureWidth,
                (unsigned long)caps.MaxTextureHeight);

    D3DPRESENT_PARAMETERS pp{};
    pp.BackBufferWidth = 1280;
    pp.BackBufferHeight = 720;
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferCount = 1;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.hDeviceWindow = reinterpret_cast<HWND>(window);
    pp.Windowed = TRUE;
    pp.EnableAutoDepthStencil = TRUE;
    pp.AutoDepthStencilFormat = D3DFMT_D24S8;
    pp.PresentationInterval = D3DPRESENT_INTERVAL_ONE;
    IDirect3DDevice9* dev = nullptr;
    HRESULT hr = d3d->CreateDevice(0, D3DDEVTYPE_HAL, pp.hDeviceWindow, D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev);
    if (FAILED(hr) || !dev) return Fail("CreateDevice", hr);
    std::printf("device created\n");

    IDirect3DVertexShader9* vs = nullptr;
    IDirect3DPixelShader9* ps = nullptr;
    if (FAILED(hr = dev->CreateVertexShader(kVs, &vs))) return Fail("CreateVertexShader", hr);
    if (FAILED(hr = dev->CreatePixelShader(kPs, &ps))) return Fail("CreatePixelShader", hr);
    const D3DVERTEXELEMENT9 decl_elems[] = {{0, 0, D3DDECLTYPE_FLOAT4, 0, D3DDECLUSAGE_POSITION, 0},
                                            {0, 16, D3DDECLTYPE_D3DCOLOR, 0, D3DDECLUSAGE_COLOR, 0},
                                            D3DDECL_END()};
    IDirect3DVertexDeclaration9* decl = nullptr;
    if (FAILED(hr = dev->CreateVertexDeclaration(decl_elems, &decl))) return Fail("CreateVertexDeclaration", hr);
    IDirect3DVertexBuffer9* vb = nullptr;
    if (FAILED(hr = dev->CreateVertexBuffer(3 * sizeof(Vertex), D3DUSAGE_WRITEONLY, 0, D3DPOOL_DEFAULT, &vb, nullptr)))
        return Fail("CreateVertexBuffer", hr);
    const Vertex tri[] = {{-0.8f, -0.8f, 0.5f, 1, 0xff00ff00}, {0.0f, 0.8f, 0.5f, 1, 0xff00ff00},
                          {0.8f, -0.8f, 0.5f, 1, 0xff00ff00}};
    void* p = nullptr;
    if (FAILED(hr = vb->Lock(0, 0, &p, 0))) return Fail("VB Lock", hr);
    std::memcpy(p, tri, sizeof(tri));
    vb->Unlock();

    bool quit = false;
    int presented = 0;
    for (int i = 0; i < frames && !quit; ++i) {
        SDL_Event e;
        while (SDL_PollEvent(&e)) quit |= e.type == SDL_QUIT;
        dev->Clear(0, nullptr, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, D3DCOLOR_XRGB(32, 0, 64), 1.0f, 0);
        dev->BeginScene();
        dev->SetRenderState(D3DRS_CULLMODE, D3DCULL_NONE);
        dev->SetVertexDeclaration(decl);
        dev->SetVertexShader(vs);
        dev->SetPixelShader(ps);
        dev->SetStreamSource(0, vb, 0, sizeof(Vertex));
        dev->DrawPrimitive(D3DPT_TRIANGLELIST, 0, 1);
        dev->EndScene();
        if (i == frames - 1 || quit) {
            // Read the frame back before presenting it: the triangle covers the centre.
            IDirect3DSurface9* bb = nullptr;
            IDirect3DSurface9* sys = nullptr;
            dev->GetBackBuffer(0, 0, D3DBACKBUFFER_TYPE_MONO, &bb);
            dev->CreateOffscreenPlainSurface(1280, 720, D3DFMT_X8R8G8B8, D3DPOOL_SYSTEMMEM, &sys, nullptr);
            if (FAILED(hr = dev->GetRenderTargetData(bb, sys))) return Fail("GetRenderTargetData", hr);
            D3DLOCKED_RECT lr{};
            if (FAILED(hr = sys->LockRect(&lr, nullptr, D3DLOCK_READONLY))) return Fail("LockRect", hr);
            auto px = [&](int x, int y) {
                return reinterpret_cast<const uint32_t*>(static_cast<const uint8_t*>(lr.pBits) + y * lr.Pitch)[x] &
                       0xffffffu;
            };
            const uint32_t centre = px(640, 400), corner = px(5, 5);
            sys->UnlockRect();
            sys->Release();
            bb->Release();
            std::printf("readback: centre %06x corner %06x\n", centre, corner);
            if (centre != 0x00ff00 || corner != 0x200040) return Fail("pixel check", 0);
        }
        if (FAILED(hr = dev->Present(nullptr, nullptr, nullptr, nullptr))) return Fail("Present", hr);
        ++presented;
    }
    std::printf("presented %d frames\n", presented);
    vb->Release();
    decl->Release();
    ps->Release();
    vs->Release();
    dev->Release();
    d3d->Release();
    SDL_DestroyWindow(window);
    SDL_Quit();
    std::printf("PASS\n");
    return 0;
}
