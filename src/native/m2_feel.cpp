// Rumble on the phone and the game's auto-aim, both of which the game keeps for a gamepad.
//
// Rumble: the game plays its force feedback effects through two methods of its options/input object (the static at
// 0x1cc65f0, returned by 0xb2e350): 0xb2e5e0 (effect id, gain, gain: one-shot effects; called for hits, shots, car
// impacts) and 0xb2e660 (effect id, device kind). Both return at once unless a pad is the active device (+0x15b0 == 1,
// device at +0x15b4) and the Vibrations option (+0x1598) is on, so with touch controls nothing ever shook. Entry hooks
// (tools/recomp/game.py PRE_HOOKS) see every call anyway and queue its strength for the touch overlay, which plays it
// on the phone's Taptic Engine (setting "vibration" in the launcher).
//
// Auto-aim: the option byte +0x1597 (AutoAim, greyed out in the menu without a pad) is copied by the aim update
// (0x98c3e0, the aim controller at 0x1cbe5e0) into the controller's +0x361 every frame, and with it set the update
// calls the aim assist 0x988a40. Nothing there asks which device aims, so the option is set here while the
// launcher's switch is on (setting auto_aim).
#include <atomic>
#include <cstdint>
#include <cstring>
#include "guest.h"

namespace native {
extern std::atomic<uint64_t> g_frames;  // d3d9.cpp
namespace {
constexpr uint32_t kOptions = 0x1cc65f0;
std::atomic<int> g_rumble{0};         // strongest effect since the overlay last took it, 0..1000
std::atomic<uint32_t> g_assist_calls{0};

void QueueRumble(int strength, uint32_t id, const char* what) {
    if (strength < 0) strength = 0;
    if (strength > 1000) strength = 1000;
    int cur = g_rumble.load(std::memory_order_relaxed);
    while (strength > cur && !g_rumble.compare_exchange_weak(cur, strength, std::memory_order_relaxed)) {}
    static int n = 0;
    if (n < 40) { ++n; Log("rumble: %s effect %u strength %d", what, id, strength); }
}
float AsFloat(uint32_t v) { float f; memcpy(&f, &v, 4); return f; }
}  // namespace

// Rumble from the host's own events (car crashes read through Lua, m2_script.cpp).
void Rumble(int strength, const char* what) { QueueRumble(strength, 0, what); }

// The aim assist flag, a few times a second from the game tick (m2_script.cpp).
void ApplyAutoAim() {
    static const int on = SettingInt("auto_aim", 0);
    if (!on) return;
    static bool once = false;
    if (!once) { once = true; Log("auto-aim: on (setting auto_aim), AutoAim option byte was %u", R8(kOptions + 0x1597)); }
    if (R8(kOptions + 0x1597) != 1) {
        W8(kOptions + 0x1597, 1);
        static int n = 0;
        if (n++ < 3) Log("auto-aim: the game's AutoAim option set (setting auto_aim)");
    }
    static uint32_t last = 0;
    static uint64_t next = 0;
    const uint64_t f = g_frames.load(std::memory_order_relaxed);
    if (f >= next) {  // once a minute: how often the assist ran
        next = f + 3600;
        const uint32_t n = g_assist_calls.load(std::memory_order_relaxed);
        if (n != last) Log("auto-aim: aim assist ran %u times", n - last);
        last = n;
    }
}
}  // namespace native

extern "C" {
// The strongest queued rumble since the last call (0..1000), for the iOS overlay.
int m2_rumble_take(void) { return native::g_rumble.exchange(0, std::memory_order_relaxed); }

void Hook_RumbleEffect(Ctx* c) {  // 0xb2e5e0: ecx options, [esp+4] effect id, [esp+8] / [esp+0xc] gains
    const uint32_t id = R32(c->esp + 4);
    float g = native::AsFloat(R32(c->esp + 8)) * native::AsFloat(R32(c->esp + 0xc));
    if (!(g > 0.0f && g < 10.0f)) g = 1.0f;
    native::QueueRumble(int(g * 700.0f), id, "one-shot");
}
void Hook_RumbleEffectDev(Ctx* c) {  // 0xb2e660: [esp+4] effect id, [esp+8] device kind (0 pad, 1 wheel)
    if (R32(c->esp + 8) != 0) return;
    native::QueueRumble(550, R32(c->esp + 4), "pad");
}
void Hook_AimAssist(Ctx*) {
    if (native::g_assist_calls.fetch_add(1, std::memory_order_relaxed) == 0) native::Log("auto-aim: the game's aim assist ran (first time)");
}  // 0x988a40
}
