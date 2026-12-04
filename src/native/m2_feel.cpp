// Rumble on the phone and the game's auto-aim, both of which the game keeps for a gamepad.
//
// Rumble: the game plays its pad effects through 0xb2e5e0 on its options/input object (the static at 0x1cc65f0,
// returned by 0xb2e350: effect id, gain, gain; hits, shots, lockpicking), which returns at once unless a pad is the
// active device, so with touch controls nothing ever shook; its car feedback (0x9bc450) is for a steering wheel only
// and its device path 0xb2e660 is never reached. Entry hooks (tools/recomp/game.py PRE_HOOKS) see the calls anyway
// and drive the motor model below, which the touch overlay plays on the Taptic Engine (setting "vibration").
//
// Auto-aim: the option byte +0x1597 (AutoAim, greyed out in the menu without a pad) is copied by the aim update
// (0x98c3e0, the aim controller at 0x1cbe5e0) into the controller's +0x361 every frame, and with it set the update
// calls the aim assist 0x988a40. Nothing there asks which device aims, so the option is set here while the
// launcher's switch is on (setting auto_aim).
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>
#include "guest.h"

// The phone's rumble is modelled on a console pad (1.2.13): two motors, a heavy one ("low") and a light buzzy one
// ("high"). Each game effect holds them at some level for its time, after which they wind down over ~80 ms; the
// road under the car is a smoothed continuous level set every frame; hits also give a transient tap. The touch
// overlay reads the motors every tick and drives one long Core Haptics hum with them (TouchOverlay.swift Rumble),
// plus a transient for the strongest tap since the last tick. 1.2.8-1.2.12 queued one number per tick and played
// it as a click + short buzz: the road came out as ~8 clicks a second, everything felt alike, and taps taken in a
// tick the overlay's 70 ms gate skipped were lost.
namespace native {
extern std::atomic<uint64_t> g_frames;  // d3d9.cpp
namespace {
constexpr uint32_t kOptions = 0x1cc65f0;
std::atomic<uint32_t> g_assist_calls{0};
double Now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
constexpr double kSpinDown = 0.08;  // a pad motor winds down over about 80 ms after its time
struct Hold { float low = 0, high = 0; double end = 0; };
std::mutex g_rm;
Hold g_holds[8];
float g_road_low = 0, g_road_high = 0;
double g_road_at = 0;
float g_tap = 0, g_tap_sharp = 0;
double g_car_hit_at = 0;
float g_car_hit_k = 0;
float Coast(float v, double end, double now) { return now <= end ? v : v * float(std::exp(-(now - end) / kSpinDown)); }
float Clamp01(float v) { return v > 0 ? (v < 1 ? v : 1) : 0; }
float AsFloat(uint32_t v) { float f; memcpy(&f, &v, 4); return f; }
}  // namespace

// A pad effect: the motors held at low / high for dur seconds, then winding down; tap > 0 adds a hit at its start.
void Impulse(float low, float high, float dur, float tap, float sharp, uint32_t id, const char* what) {
    low = Clamp01(low);
    high = Clamp01(high);
    tap = Clamp01(tap);
    const double now = Now();
    {
        std::lock_guard<std::mutex> lock(g_rm);
        int slot = 0;
        float weakest = 2;
        for (int i = 0; i < 8; ++i) {
            const Hold& h = g_holds[i];
            const float v = std::max(Coast(h.low, h.end, now), Coast(h.high, h.end, now));
            if (v < weakest) { weakest = v; slot = i; }
        }
        g_holds[slot] = Hold{low, high, now + std::max(0.02f, dur)};
        if (tap > g_tap) { g_tap = tap; g_tap_sharp = Clamp01(sharp); }
    }
    static int n = 0;
    if (n < 300) { ++n; Log("rumble: %s id %u low %.2f high %.2f %.0f ms tap %.2f", what, id, low, high, dur * 1000.0f, tap); }
}

// The road's continuous rumble, every frame from the car hook; it fades out by itself 150 ms after the last call.
void RoadLevel(float low, float high) {
    std::lock_guard<std::mutex> lock(g_rm);
    g_road_low = Clamp01(low);
    g_road_high = Clamp01(high);
    g_road_at = Now();
}

// A car crash seen through Lua (m2_script.cpp: a speed drop or new damage, ~15 Hz). The car hook usually felt it
// already: within 350 ms it only counts when clearly harder than the hook's.
void Rumble(int strength, const char* what) {
    const float k = Clamp01(float(strength) / 1000.0f);
    {
        std::lock_guard<std::mutex> lock(g_rm);
        if (Now() - g_car_hit_at < 0.35 && k <= g_car_hit_k + 0.1f) return;
    }
    Impulse(0.8f * k, k, 0.12f + 0.25f * k, k, 0.35f, 0, what);
}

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
// The motors right now (0..1, low the heavy one), for the overlay's hum.
void m2_rumble_motors(float* low, float* high) {
    const double now = native::Now();
    std::lock_guard<std::mutex> lock(native::g_rm);
    float lo = 0, hi = 0;
    for (const auto& h : native::g_holds) {
        lo = std::max(lo, native::Coast(h.low, h.end, now));
        hi = std::max(hi, native::Coast(h.high, h.end, now));
    }
    if (now - native::g_road_at < 0.15) { lo = std::max(lo, native::g_road_low); hi = std::max(hi, native::g_road_high); }
    *low = lo;
    *high = hi;
}
// The strongest hit since the last call: 1 with its strength and sharpness (0..1), or 0.
int m2_rumble_tap(float* strength, float* sharpness) {
    std::lock_guard<std::mutex> lock(native::g_rm);
    if (native::g_tap <= 0) return 0;
    *strength = native::g_tap;
    *sharpness = native::g_tap_sharp;
    native::g_tap = 0;
    return 1;
}
// Everything queued dropped (paused, vibration off, a pad in use).
void m2_rumble_clear(void) {
    std::lock_guard<std::mutex> lock(native::g_rm);
    for (auto& h : native::g_holds) h = native::Hold{};
    native::g_tap = 0;
    native::g_road_at = 0;
}

// 0xb2e5e0: ecx options, [esp+4] effect id, [esp+8] / [esp+0xc] gains (1.0 from every caller). The ids, from the
// callers: 0 the player took damage (type 0, bullets), 1 damage types 1-2 (melee, falls), 5 a weapon action, 10-14
// lockpicking, 27-34 a human property (unidentified: barely felt), the rest animation events (42 the pistol's shot).
void Hook_RumbleEffect(Ctx* c) {
    const uint32_t id = R32(c->esp + 4);
    float g = native::AsFloat(R32(c->esp + 8)) * native::AsFloat(R32(c->esp + 0xc));
    if (!(g > 0.0f && g < 10.0f)) g = 1.0f;
    g = std::min(g, 1.5f);
    struct Fx { float low, high, dur, tap, sharp; const char* what; };
    Fx fx;
    if (id == 0) fx = {0.85f, 0.55f, 0.22f, 0.90f, 0.50f, "player shot"};
    else if (id == 1) fx = {0.65f, 0.80f, 0.18f, 0.80f, 0.35f, "player hit"};
    else if (id == 5) fx = {0.00f, 0.20f, 0.05f, 0.30f, 0.80f, "weapon action"};
    else if (id >= 10 && id <= 14) fx = {0.00f, 0.15f, 0.04f, 0.35f, 0.95f, "lockpick"};
    else if (id == 42) fx = {0.30f, 0.60f, 0.07f, 0.70f, 0.85f, "pistol shot"};
    else if (id >= 27 && id <= 34) fx = {0.00f, 0.10f, 0.05f, 0.00f, 0.00f, "human property"};
    else fx = {0.15f, 0.40f, 0.08f, 0.45f, 0.65f, "anim event"};
    native::Impulse(fx.low * g, fx.high * g, fx.dur, fx.tap * g, fx.sharp, id, fx.what);
}

// 0x9bc450 (thiscall: ecx the car, [esp+4] dt), every frame for every car. Its force feedback, written for a steering
// wheel only, is skipped unless the last input device was a wheel ([0x1cbecbc] == 1), so with touch the car never
// shook. Read here, before that test, for the player's car (flag 0x10 at +0xca8), with the game's own formulas
// (0x9bc4b0..0x9bc9f0; strong = the heavy motor, weak = the light one):
//   crash  f32 0x1ab5a80  the speed change from this frame's collisions, km/h: an event above 2 (to 80)
//   impact f32 0x1ab5a88  a contact force: an event above 5 (to 100)
//   road   f32 0x1ab5a90  wheel slip / bumps, times the car's factor +0xe84, at least 7.11 on a gear / landing flag
//                         ([[car+0x8f0]+8] & 0xf), to 20: a continuous level, light from 1.1, heavy from 9
// A crash or impact counts only when its value changed (a value left standing repeated every 250 ms in 1.2.12) and
// the last one has run its time or this one is harder (the game's own rule, its peaks kept here).
void Hook_CarFeedback(Ctx* c) {
    const uint32_t car = c->ecx;
    if (!(R32(car + 0xca8) & 0x10u)) return;
    const double now = native::Now();
    auto hit = [&](float strong, float weak, float dur, const char* what) {
        {
            std::lock_guard<std::mutex> lock(native::g_rm);
            native::g_car_hit_at = now;
            native::g_car_hit_k = std::max(strong, weak);
        }
        native::Impulse(strong, weak, dur, std::max(strong, 0.7f * weak), strong > 0 ? 0.25f : 0.5f, 0, what);
    };
    static uint32_t s_car = 0;
    static float s_crash_last = 0, s_crash_peak = 0, s_imp_last = 0, s_imp_peak = 0;
    static double s_crash_end = 0, s_imp_end = 0;
    static float s_lo = 0, s_hi = 0;  // the smoothed road
    static double s_t = 0;
    // another car, or the first frame after a while out of the car: nothing carried over (a hum on entering)
    if (car != s_car || now - s_t > 0.3) { s_car = car; s_crash_peak = s_imp_peak = 0; s_crash_end = s_imp_end = 0; s_lo = s_hi = 0; }
    const float crash = RF32(0x1ab5a80u);
    if (crash > 2.0f && crash != s_crash_last) {
        const float v = std::min(crash, 80.0f);
        if (now >= s_crash_end || v > s_crash_peak) {
            float strong, weak, dur;
            if (v < 30.0f) { const float t = (v - 2.0f) / 28.0f; strong = 0; weak = 0.2f + 0.8f * t; dur = 0.15f + 0.2f * t; }
            else { const float t = (v - 30.0f) / 40.0f; strong = std::min(1.0f, 0.2f + 0.8f * t); weak = 1; dur = 0.35f + 0.2f * t; }
            hit(strong, weak, dur, "car crash");
            s_crash_peak = v;
            s_crash_end = now + dur;
        }
    }
    if (now >= s_crash_end) s_crash_peak = 0;
    s_crash_last = crash;
    const float impact = RF32(0x1ab5a88u);
    if (impact > 5.0f && impact != s_imp_last) {
        const float v = std::min(impact, 100.0f);
        if (now >= s_imp_end || v > s_imp_peak) {
            float strong, weak, dur;
            if (v < 40.0f) { const float t = (v - 5.0f) / 35.0f; strong = 0; weak = 0.2f + 0.8f * t; dur = 0.2f + 0.15f * t; }
            else { const float t = (v - 40.0f) / 60.0f; strong = std::min(1.0f, 0.2f + 0.8f * t); weak = 1; dur = 0.35f + 0.2f * t; }
            hit(strong, weak, dur, "car impact");
            s_imp_peak = v;
            s_imp_end = now + dur;
        }
    }
    if (now >= s_imp_end) s_imp_peak = 0;
    s_imp_last = impact;
    float road = RF32(0x1ab5a90u);
    const uint32_t ffb = R32(car + 0x8f0);
    if (ffb >= 0x10000u && ffb < 0xfff00000u && (R32(ffb + 8) & 0xfu)) road = std::max(road, 7.11f);
    const float mul = RF32(car + 0xe84);
    if (mul > 0.0f && mul < 10.0f) road *= mul;
    road = std::min(road, 20.0f);
    float lo = 0, hi = 0;
    if (road >= 1.1f) {
        hi = 0.08f + 0.22f * std::min(1.0f, (road - 1.1f) / 7.9f);                      // texture: the light motor
        if (road >= 9.0f) lo = 0.25f + 0.45f * std::min(1.0f, (road - 9.0f) / 11.0f);  // rough ground: the heavy one
    }
    const float dt = float(std::clamp(now - s_t, 0.0, 0.1));
    s_t = now;
    // a bump lasts a frame or two: up at once, then down over ~200 ms, like a pad motor spinning down
    auto follow = [dt](float& v, float x) { if (x > v) v = x; else v += (x - v) * (1.0f - std::exp(-dt / 0.2f)); };
    follow(s_lo, lo);
    follow(s_hi, hi);
    native::RoadLevel(s_lo, s_hi);
    static double s_log = 0;  // the road now and then, so a phone log shows how often it is on
    if ((s_lo > 0.02f || s_hi > 0.02f) && now - s_log > 2.0) { s_log = now; native::Log("rumble: road low %.2f high %.2f (raw %.1f)", s_lo, s_hi, road); }
}

// 0xb2e660 (effect object, device kind): the car's wheel path, never reached on iOS (its caller needs a wheel); logged
// in case it ever is, otherwise ignored (the car's effects come from Hook_CarFeedback)
void Hook_RumbleEffectDev(Ctx* c) {
    static int n = 0;
    if (n++ < 20) native::Log("rumble: device effect %08x kind %u (ignored)", R32(c->esp + 4), R32(c->esp + 8));
}
void Hook_AimAssist(Ctx*) {
    if (native::g_assist_calls.fetch_add(1, std::memory_order_relaxed) == 0) native::Log("auto-aim: the game's aim assist ran (first time)");
}  // 0x988a40
}
