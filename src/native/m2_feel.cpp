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
#include <algorithm>
#include <atomic>
#include <chrono>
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
    static int n = 0, road = 0;
    const bool is_road = what[0] == 'r' && what[1] == 'o';  // the road buzz repeats: only its first few
    if (n < 60 && (!is_road || road++ < 5)) { ++n; Log("rumble: %s effect %u strength %d", what, id, strength); }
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

// 0xb2e5e0: ecx options, [esp+4] effect id, [esp+8] / [esp+0xc] gains (1.0 from every caller). The ids, from the
// callers: 0 the player took damage (type 0, bullets), 1 damage types 1-2 (melee, falls), 5 a weapon action, 10-14
// lockpicking, 27-34 a human property, the rest animation events (42 the pistol's shot).
void Hook_RumbleEffect(Ctx* c) {
    const uint32_t id = R32(c->esp + 4);
    float g = native::AsFloat(R32(c->esp + 8)) * native::AsFloat(R32(c->esp + 0xc));
    if (!(g > 0.0f && g < 10.0f)) g = 1.0f;
    const int base = id <= 1 ? 900 : (id >= 10 && id <= 14) ? 380 : 700;
    native::QueueRumble(int(g * float(base)), id, id <= 1 ? "player hit" : "one-shot");
}

// 0x9bc450 (thiscall: ecx the car, [esp+4] dt), every frame for every car. Its force feedback, written for a steering
// wheel only, is skipped unless the last input device was a wheel ([0x1cbecbc] == 1), so with touch the car never
// shook. Read here, before that test, for the player's car (flag 0x10 at +0xca8), with the game's own formulas
// (0x9bc4b0..0x9bc9f0):
//   crash  f32 0x1ab5a80  the speed change from this frame's collisions, km/h: an event above 2 (to 80); below 30 the
//                         weak motor 0.2..1, from 30 the strong one 0.2..1 too
//   impact f32 0x1ab5a88  a contact force: an event above 5 (to 100), the same shape with 40 as the step
//   road   f32 0x1ab5a90  wheel slip / bumps, times the car's factor +0xe84, at least 7.11 on a gear / landing flag
//                         ([[car+0x8f0]+8] & 0xf), to 20: a light continuous rumble from 1.1, strong from 9
// A new crash or impact plays when its value changed and the last one has run its time or this one is harder (the
// game's own rule, with its peaks kept here since its wheel branch never runs).
void Hook_CarFeedback(Ctx* c) {
    const uint32_t car = c->ecx;
    if (!(R32(car + 0xca8) & 0x10u)) return;
    using clk = std::chrono::steady_clock;
    const double now = std::chrono::duration<double>(clk::now().time_since_epoch()).count();
    auto play = [&](float strong, float weak, const char* what) {
        const float k = std::max(strong, weak * 0.75f);
        native::QueueRumble(int(k * 1000.0f), 0, what);
    };
    // crash
    static float s_crash_last = 0, s_crash_peak = 0;
    static double s_crash_end = 0;
    float crash = RF32(0x1ab5a80u);
    if (crash > 2.0f && crash != s_crash_last) {
        const float v = std::min(crash, 80.0f);
        if (now >= s_crash_end || v > s_crash_peak) {
            float strong, weak, dur;
            if (v < 30.0f) { const float t = (v - 2.0f) / 28.0f; strong = 0; weak = 0.2f + 0.8f * t; dur = 0.15f + 0.2f * t; }
            else { const float t = (v - 30.0f) / 40.0f; strong = std::min(1.0f, 0.2f + 0.8f * t); weak = 1; dur = 0.35f + 0.2f * t; }
            play(strong, weak, "car crash");
            s_crash_peak = v;
            s_crash_end = now + dur;
        }
    }
    if (now >= s_crash_end) s_crash_peak = 0;
    s_crash_last = crash;
    // impact
    static float s_imp_peak = 0;
    static double s_imp_end = 0;
    const float impact = RF32(0x1ab5a88u);
    if (impact > 5.0f) {
        const float v = std::min(impact, 100.0f);
        if (now >= s_imp_end || v > s_imp_peak) {
            float strong, weak, dur;
            if (v < 40.0f) { const float t = (v - 5.0f) / 35.0f; strong = 0; weak = 0.2f + 0.8f * t; dur = 0.2f + 0.15f * t; }
            else { const float t = (v - 40.0f) / 60.0f; strong = std::min(1.0f, 0.2f + 0.8f * t); weak = 1; dur = 0.35f + 0.2f * t; }
            play(strong, weak, "car impact");
            s_imp_peak = v;
            s_imp_end = now + dur;
        }
    }
    if (now >= s_imp_end) s_imp_peak = 0;
    // road: a light buzz every 120 ms while it lasts
    float road = RF32(0x1ab5a90u);
    const uint32_t ffb = R32(car + 0x8f0);
    if (ffb >= 0x10000u && ffb < 0xfff00000u && (R32(ffb + 8) & 0xfu)) road = std::max(road, 7.11f);
    const float mul = RF32(car + 0xe84);
    if (mul > 0.0f && mul < 10.0f) road *= mul;
    road = std::min(road, 20.0f);
    static double s_road_next = 0;
    if (road >= 1.1f && now >= s_road_next) {
        const float k = road < 9.0f ? 0.12f + 0.28f * (road - 1.1f) / 7.9f : 0.45f + 0.4f * (road - 9.0f) / 11.0f;
        native::QueueRumble(int(k * 1000.0f), 0, "road");
        s_road_next = now + 0.12;
    }
}
void Hook_RumbleEffectDev(Ctx* c) {  // 0xb2e660: [esp+4] effect id, [esp+8] device kind (0 pad, 1 wheel)
    if (R32(c->esp + 8) != 0) return;
    native::QueueRumble(550, R32(c->esp + 4), "pad");
}
void Hook_AimAssist(Ctx*) {
    if (native::g_assist_calls.fetch_add(1, std::memory_order_relaxed) == 0) native::Log("auto-aim: the game's aim assist ran (first time)");
}  // 0x988a40
}
