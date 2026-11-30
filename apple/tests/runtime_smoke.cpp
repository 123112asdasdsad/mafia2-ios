// Bring-up test of the real native host on Apple (macOS now, iOS through the same sources): guest memory, the PE
// loader, recompiled x86 code (apple/tests/make_test_pe.py -> recomp.py -> clang arm64), the dispatcher, import thunks,
// TSO atomics across threads, fibers, and then the graphics device the game gets: SDL window -> MoltenVK -> DXVK
// D3D9 device. No game files are involved. Exit 0 = everything passed.
//
// Linked with every host object, main.cpp compiled with -Dmain=m2_host_main (the game's own entry stays intact).
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <d3d9.h>
#include <pthread.h>
#include <sys/mman.h>
#include <TargetConditionals.h>

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "../../src/native/guest.h"
#include "../../src/native/win.h"

using namespace native;

namespace native {
extern thread_local Ctx* tl_ctx;
}

namespace {

int g_failures = 0;

void Check(bool ok, const char* what, long long got, long long want) {
    std::printf("%s %-34s got %lld want %lld\n", ok ? "ok  " : "FAIL", what, got, want);
    if (!ok) ++g_failures;
}

// GuestCall for functions that return in st0 (x87).
double GuestCallSt0(uint32_t va, std::initializer_list<uint32_t> args) {
    RecompFn fn = RecompLookup(va);
    if (!fn) Fatal("no recompiled function at %08x", va);
    GuestThread* t = CurrentThread();
    Ctx ctx;
    std::memset(&ctx, 0, sizeof ctx);
    ctx.esp = (t->stack_hi - 64) & ~15u;
    ctx.fs_base = t->teb;
    ctx.stack_lo = t->stack_lo;
    ctx.stack_hi = t->stack_hi;
    ctx.fpu_cw = 0x027f;
    const uint32_t* a = args.end();
    while (a != args.begin()) Push32(&ctx, *--a);
    Push32(&ctx, 0xfffffff0u);
    fn(&ctx);
    return ctx.st[ctx.st_top & 7];
}

uint32_t Bits(float f) {
    uint32_t b;
    std::memcpy(&b, &f, 4);
    return b;
}

// m2test.dll!ProbeSp: the deepest host stack pointer reached by guest code (make_test_pe.py rec()).
std::atomic<uintptr_t> g_probe_sp{0};
void ProbeSp(Ctx* c) {
    g_probe_sp.store(reinterpret_cast<uintptr_t>(__builtin_frame_address(0)));
    Return(c, 0, 0);
}
const ImportDef kTestImports[] = {{"m2test.dll", "ProbeSp", ProbeSp}};
ImportRegistrar g_test_imports(kTestImports);

constexpr uint32_t kRec = 0x401090;
// Host stack bytes per nested guest call: rec(0) and rec(n) from the same host frame.
double StackPerGuestCall(int n) {
    GuestCall(kRec, {0});
    const uintptr_t top = g_probe_sp.load();
    GuestCall(kRec, {uint32_t(n)});
    return double(top - g_probe_sp.load()) / n;
}
struct DeepRun {
    int depth;
    double per_call;
};
void* DeepMain(void* p) {
    auto* d = static_cast<DeepRun*>(p);
    AttachThread(4u << 20);
    d->per_call = StackPerGuestCall(d->depth);
    return nullptr;
}

constexpr uint32_t kAdd = 0x401000, kSum = 0x401010, kCallPtr = 0x401020, kFmul = 0x401030, kSse = 0x401040,
                   kXadd = 0x401060, kTid = 0x401070, kFiber = 0x401080;

// Worker: a host thread with its own guest TEB and stack, hammering one guest counter with lock xadd.
struct Worker {
    uint32_t counter;
    int n;
};
void* WorkerMain(void* p) {
    auto* w = static_cast<Worker*>(p);
    AttachThread(1u << 20);
    for (int i = 0; i < w->n; ++i) GuestCall(kXadd, {w->counter});
    return nullptr;
}

int GraphicsTest() {
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) {
        std::printf("FAIL SDL_Init: %s\n", SDL_GetError());
        return 1;
    }
    SDL_Window* w = SDL_CreateWindow("mafia2 runtime smoke", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 1280, 720,
                                     SDL_WINDOW_VULKAN | SDL_WINDOW_ALLOW_HIGHDPI);
    if (!w) {
        std::printf("FAIL SDL_CreateWindow: %s\n", SDL_GetError());
        return 1;
    }
    char hex[32];
    std::snprintf(hex, sizeof hex, "%llx", (unsigned long long)(uintptr_t)SDL_Vulkan_GetVkGetInstanceProcAddr());
    setenv("DXVK_VK_GIPA", hex, 1);
    setenv("DXVK_WSI_DRIVER", "SDL2", 0);
    IDirect3D9* d3d = Direct3DCreate9(D3D_SDK_VERSION);
    Check(d3d != nullptr, "Direct3DCreate9", d3d != nullptr, 1);
    if (!d3d) return 1;
    D3DADAPTER_IDENTIFIER9 id{};
    d3d->GetAdapterIdentifier(0, 0, &id);
    std::printf("     adapter: %s\n", id.Description);
    int dw = 0, dh = 0;
    SDL_Vulkan_GetDrawableSize(w, &dw, &dh);
    D3DPRESENT_PARAMETERS pp{};
    pp.BackBufferWidth = UINT(dw);
    pp.BackBufferHeight = UINT(dh);
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferCount = 1;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.hDeviceWindow = reinterpret_cast<HWND>(w);
    pp.Windowed = TRUE;
    pp.EnableAutoDepthStencil = TRUE;
    pp.AutoDepthStencilFormat = D3DFMT_D24S8;
    IDirect3DDevice9* dev = nullptr;
    HRESULT hr = d3d->CreateDevice(0, D3DDEVTYPE_HAL, pp.hDeviceWindow, D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev);
    Check(SUCCEEDED(hr) && dev, "CreateDevice (DXVK on MoltenVK)", hr, 0);
    if (!dev) return 1;
    int presented = 0;
    for (int i = 0; i < 30; ++i) {
        SDL_Event e;
        while (SDL_PollEvent(&e)) {
        }
        dev->Clear(0, nullptr, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, D3DCOLOR_XRGB(40, 0, 0), 1.0f, 0);
        presented += SUCCEEDED(dev->Present(nullptr, nullptr, nullptr, nullptr));
    }
    Check(presented == 30, "Present x30", presented, 30);
    dev->Release();
    d3d->Release();
    SDL_DestroyWindow(w);
    SDL_Quit();
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
#if defined(__APPLE__) && TARGET_OS_IPHONE
    // iOS: the test image is a resource of the app; results also go to Documents/runtime_smoke.txt
    static std::string image = std::string(SDL_GetBasePath()) + "test.exe";
    static char* ios_argv[] = {argv[0], image.data(), nullptr};
    argc = 2;
    argv = ios_argv;
    if (const char* home = getenv("HOME")) freopen((std::string(home) + "/Documents/runtime_smoke.txt").c_str(), "w", stdout);
    setvbuf(stdout, nullptr, _IOLBF, 0);
#endif
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s <test.exe> [--no-graphics]\n", argv[0]);
        return 2;
    }
    const bool graphics = !(argc > 2 && std::strcmp(argv[2], "--no-graphics") == 0);
    setenv("MAFIA2RE_WATCHDOG", "0", 1);
    // The environment the process got: under LiveContainer these are LiveContainer's (entitlements, main stack).
    std::printf("env  main thread stack %zu KiB, base path %s\n", pthread_get_stacksize_np(pthread_self()) >> 10,
                SDL_GetBasePath() ? SDL_GetBasePath() : "?");
#if defined(__APPLE__) && TARGET_OS_IPHONE
    std::printf("env  %llu MiB available before the memory limit\n", (unsigned long long)(M2AvailPhysBytes() >> 20));
#endif
    {
        void* probe = mmap(nullptr, 1ull << 32, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
        std::printf("env  4 GiB address window: %s\n", probe == MAP_FAILED ? "NOT available (2 GiB fallback)" : "available");
        if (probe != MAP_FAILED) munmap(probe, 1ull << 32);
    }
    std::fflush(stdout);

    InitGuestMemory();
    GuestThread* main_thread = AttachThread(1u << 20);
    Check(main_thread != nullptr, "AttachThread (main)", main_thread != nullptr, 1);
#ifdef RECOMP_GUEST_BASE_DYNAMIC
    std::printf("env  guest window at %#llx\n", (unsigned long long)RecompGuestBase);
#endif
    if (!LoadImage(argv[1], &g_engine, kEngineBase)) {
        std::printf("FAIL LoadImage %s\n", argv[1]);
        return 1;
    }
    g_engine_lo = g_engine.base;
    g_engine_hi = g_engine.base + g_engine.size;
    RecompLookup(0);

    Check(GuestCall(kAdd, {40, 2}) == 42, "add(40, 2)", GuestCall(kAdd, {40, 2}), 42);
    Check(GuestCall(kSum, {100}) == 5050, "sum loop(100)", GuestCall(kSum, {100}), 5050);
    Check(GuestCall(kCallPtr, {kAdd}) == 12, "indirect call via dispatcher", GuestCall(kCallPtr, {kAdd}), 12);
    const double prod = GuestCallSt0(kFmul, {Bits(1.5f), Bits(-4.0f)});
    Check(prod == -6.0, "x87 fld/fmul (x1000)", (long long)std::lround(prod * 1000), -6000);
    Check(GuestCall(kSse, {Bits(1.5f), Bits(2.25f)}) == 3, "sse addss/cvttss2si", GuestCall(kSse, {Bits(1.5f), Bits(2.25f)}),
          3);
    const uint32_t cell = HeapAlloc(4);
    W32(cell, 41);
    const uint32_t old = GuestCall(kXadd, {cell});
    Check(old == 41 && R32(cell) == 42, "lock xadd", R32(cell), 42);
    const uint32_t tid = GuestCall(kTid, {});
    Check(tid != 0, "import thunk GetCurrentThreadId", tid != 0, 1);

    // Threads: 4 guest threads x 100000 locked increments on one guest counter.
    const uint32_t counter = HeapAlloc(4);
    W32(counter, 0);
    std::vector<pthread_t> threads(4);
    Worker work{counter, 100000};
    for (auto& t : threads) {
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setstacksize(&attr, 16u << 20);
        pthread_create(&t, &attr, WorkerMain, &work);
        pthread_attr_destroy(&attr);
    }
    for (auto& t : threads) pthread_join(t, nullptr);
    Check(R32(counter) == 400000, "4 threads x 100000 lock xadd", R32(counter), 400000);

    // Recursion: host stack per nested guest call, and how deep the main thread's stack lets the guest go (LiveContainer
    // runs apps on its own ~1 MiB main thread, where the game's main loop runs).
    {
        const double per = StackPerGuestCall(200);
        const size_t main_stack = pthread_get_stacksize_np(pthread_self());
        std::printf("env  host stack per nested guest call: %.0f bytes -> about %zu nested calls fit in the main stack\n", per,
                    per > 0 ? size_t(double(main_stack) / per) : 0);
        Check(per > 0 && per < 4096, "recursion 200 deep (main thread)", (long long)per, 1);
        DeepRun deep{20000, 0};
        pthread_t th;
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setstacksize(&attr, 64u << 20);
        pthread_create(&th, &attr, DeepMain, &deep);
        pthread_attr_destroy(&attr);
        pthread_join(th, nullptr);
        Check(deep.per_call > 0, "recursion 20000 deep (64 MiB thread)", (long long)deep.per_call, 1);
        // The game's path on iOS (main.cpp): the main thread itself switched to a 64 MiB host stack (thread.cpp).
        struct OnMain {
            static void Run(void* p) { static_cast<DeepRun*>(p)->per_call = StackPerGuestCall(static_cast<DeepRun*>(p)->depth); }
        };
        DeepRun main_deep{100000, 0};
        RunOnLargeStack(64u << 20, OnMain::Run, &main_deep);
        Check(main_deep.per_call > 0, "recursion 100000 deep, main thread", (long long)main_deep.per_call, 1);
    }

    // Fibers: the main thread becomes a fiber, a guest fiber switches back to it through the SwitchToFiber import.
    const uint32_t main_fiber = FiberConvertThread(0);
    const uint32_t fiber = FiberCreate(0, kFiber, main_fiber);
    int switches = 0;
    for (int i = 0; i < 3; ++i) {
        FiberSwitch(fiber);
        ++switches;
    }
    Check(switches == 3, "fiber round trips", switches, 3);

    if (graphics && GraphicsTest() != 0) ++g_failures;
    std::printf(g_failures ? "FAILED (%d)\n" : "PASS\n", g_failures);
    return g_failures ? 1 : 0;
}
