#include <algorithm>
#include <cmath>
#include <utility>
// Host-side Lua: runs a chunk inside the game's own Lua state. The chunk runs from the main thread's game tick, where no
// Lua is on the stack; the state comes from the first lua_pcall. A chunk arrives as the file
// lua_cmd.lua in the working folder and its result (or error) goes to lua_out.txt. Base for the multiplayer layer.
#include <sys/stat.h>
#include <unistd.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "guest.h"
namespace native { void Rumble(int strength, const char* what); }

namespace native {
extern std::atomic<uint64_t> g_frames;
namespace {
// Lua 5.1 in mafia2.exe (found through the base library's luaL_Reg table; see docs/multiplayer.md)
constexpr uint32_t kGetTop = 0x5d2800, kSetTop = 0x5d2820, kToLString = 0x5d3060, kLoadBuffer = 0x5d5bd0, kPCall = 0x5d3f80;
constexpr uint32_t kBufSize = 1 << 16;

thread_local bool t_inside = false;
uint64_t g_next_check = 0;
uint32_t g_L = 0;

uint32_t Eval(Ctx* c, uint32_t L, const std::string& src, std::string& out) {
    static uint32_t buf = HeapAlloc(kBufSize);
    if (src.size() >= kBufSize - 16) return 1;
    memcpy(G(buf), src.data(), src.size());
    memcpy(G(buf + kBufSize - 16), "=host", 6);
    uint32_t top = GuestCallFrom(c, kGetTop, {L});
    uint32_t status = GuestCallFrom(c, kLoadBuffer, {L, buf, uint32_t(src.size()), buf + kBufSize - 16, 0});
    if (status == 0) status = GuestCallFrom(c, kPCall, {L, 0, 1, 0});
    uint32_t s = GuestCallFrom(c, kToLString, {L, 0xffffffffu, 0});
    out = s ? Str(s) : "(no string result)";
    GuestCallFrom(c, kSetTop, {L, top});
    return status;
}

// Player state for the touch controls: "<bits>|<what GetOwner returned>". Bit 1: a player exists, bit 2: the player
// sits in a vehicle (GetOwner returns something other than the player).
const char kStateChunk[] = R"(local p = game and game.game and game.game:GetActivePlayer()
if not p then return "0|" end
local tok, t = pcall(game.game.GetMissionTime, game.game)
local function q(n) local k, f = pcall(function() return p[n] end)
  if k and type(f) == "function" then local a, v = pcall(f, p) if a then return tostring(v) end end return "?" end
local ts = "|x=" .. q("InventoryGetSelected") .. "," .. q("IsInCover") .. "," .. q("AreControlsLocked") .. ","
  .. q("GetControlStyleStr") .. "|t=" .. (tok and tostring(t) or "?")
local ok, o = pcall(p.GetOwner, p)
if ok and o ~= nil and o ~= p then
  local sk, sp = pcall(o.GetSpeedFloat, o)
  local dk, dm = pcall(o.GetDamage, o)
  return "3|" .. tostring(o) .. ts .. "|c=" .. (sk and tostring(sp) or "?") .. "," .. (dk and tostring(dm) or "?")
end
return "1|" .. tostring(ok) .. ":" .. tostring(o) .. ts)";

// Logged once per run when the player first exists: which methods the wrappers have, to check the state chunk.
const char kProbeChunk[] = R"(local p = game.game:GetActivePlayer()
local out = {}
local function names(t)
  local m, mt, n = {}, getmetatable(t), 0
  while mt and n < 5 do
    local idx = rawget(mt, "__index")
    if type(idx) == "table" then for k in pairs(idx) do m[#m + 1] = tostring(k) end end
    mt = type(idx) == "table" and getmetatable(idx) or nil
    n = n + 1
  end
  table.sort(m)
  return table.concat(m, ",")
end
local g = {}
for k in pairs(game) do g[#g + 1] = tostring(k) end
out[#out + 1] = "game: " .. table.concat(g, ",")
out[#out + 1] = "player: " .. names(p)
return table.concat(out, "\n"))";

std::atomic<int> g_state{0};  // bits for nativeGameState: 1 player, 2 in a vehicle, 8 the state chunk works
std::string g_last_state;
bool g_last_paused = false;
std::atomic<uint64_t> g_state_frame{0};  // the frame the state was last read on
bool g_probed = false;

// Runs the state chunk on L; publishes the result only when `publish` (L is the state that has the player).
int UpdateState(Ctx* c, uint32_t L, bool publish = true) {
    std::string out;
    uint32_t status = Eval(c, L, kStateChunk, out);
    int bits = 0;
    if (status == 0) bits = 8 | ((out.size() && out[0] == '1') ? 1 : 0) | ((out.size() && out[0] == '3') ? 3 : 0);
    if (!publish) return bits;
    // The mission clock stands still while the game is paused (pause menu, map, settings): 32 for the touch controls.
    const uint64_t frame = g_frames.load(std::memory_order_relaxed);
    const size_t tpos = out.find("|t=");
    const size_t cpos = out.find("|c=");
    const std::string clock = tpos == std::string::npos ? std::string() : out.substr(tpos + 3, cpos == std::string::npos ? std::string::npos : cpos - tpos - 3);
    // "|c=<speed>,<damage>" in a car: a sudden stop or new damage is a crash, felt on the phone (m2_feel.cpp)
    {
        static float s_speed = -1, s_damage = -1;
        float sp = -1, dm = -1;
        if (cpos != std::string::npos) sscanf(out.c_str() + cpos + 3, "%f,%f", &sp, &dm);
        if (sp >= 0 && s_speed >= 0) {
            const float drop = s_speed - sp;            // km/h lost since the last read (~1/15 s)
            const float hit = dm > s_damage && s_damage >= 0 ? dm - s_damage : 0;
            if (drop > 9.0f || hit > 0.5f) {
                const int strength = int(std::min(1000.0f, 350.0f + drop * 22.0f + hit * 40.0f));
                native::Rumble(strength, "car crash");
            }
        }
        s_speed = sp;
        s_damage = dm;
    }
    static std::string s_clock;
    static uint64_t s_clock_frame = 0;
    if (clock != s_clock) {
        s_clock = clock;
        s_clock_frame = frame;
    }
    // A car whose speed changes between reads is a running game (physics stands still in a real pause): the mission
    // clock alone stalled at times while driving, and the "paused" bit then switched the touch controls to the menu
    // set mid-drive (1.2.12 log: 152.6-158.4 s in a car). 262144: the player's car is moving (a scripted lock in a
    // moving car is then not taken for a cutscene at once, TouchOverlay.swift).
    {
        static bool s_valid = false;
        static float s_sp_seen = 0;
        float sp = 0, dm = 0;
        const bool valid = cpos != std::string::npos && sscanf(out.c_str() + cpos + 3, "%f,%f", &sp, &dm) >= 1;
        if (valid && s_valid && std::fabs(sp - s_sp_seen) > 0.01f) s_clock_frame = frame;
        if (valid && std::fabs(sp) > 1.0f) bits |= 262144;  // reversing too, in case the speed is signed
        s_valid = valid;
        s_sp_seen = sp;
    }
    if ((bits & 1) && !clock.empty() && clock != "?" && frame - s_clock_frame > 40) bits |= 32;
    g_state_frame.store(frame, std::memory_order_relaxed);
    // "|x=<selected weapon>,<in cover>,<controls locked>,<control style>": the situation for the touch controls.
    // 64 the player's controls are locked (a scripted scene, a shop's menu), 128 in cover, 256 no weapon in hand
    // (weapon 1 and below: fists).
    const size_t xpos = out.find("|x=");
    std::string extra = xpos == std::string::npos ? std::string() : out.substr(xpos + 3, (tpos == std::string::npos ? out.size() : tpos) - xpos - 3);
    {
        char sel[32] = "", cover[16] = "", locked[16] = "", style[64] = "";
        sscanf(extra.c_str(), "%31[^,],%15[^,],%15[^,],%63s", sel, cover, locked, style);
        if ((bits & 1) && (strstr(style, "FIGHT") || strstr(style, "MELEE") || strstr(style, "BOX"))) bits |= 512;  // a fist fight
        if (bits & 1) {
            if (!strcmp(locked, "true")) bits |= 64;
            if (!strcmp(cover, "true")) bits |= 128;
            if (sel[0] && sel[0] != '?' && atoi(sel) <= 1) bits |= 256;
        }
        g_state.store(bits, std::memory_order_relaxed);
    }
    static std::string s_extra;
    if (extra != s_extra) {
        Log("player situation: weapon,cover,locked,style = %s", extra.c_str());
        s_extra = extra;
    }
    const std::string shown = xpos == std::string::npos ? (tpos == std::string::npos ? out : out.substr(0, tpos)) : out.substr(0, xpos);
    if (shown != g_last_state || ((bits & 32) != 0) != g_last_paused) {
        Log("player state: status %u: %.200s%s", status, shown.c_str(), bits & 32 ? " (paused)" : "");
        g_last_state = shown;
        g_last_paused = (bits & 32) != 0;
    }
    if ((bits & 1) && !g_probed) {
        g_probed = true;
        Eval(c, L, kProbeChunk, out);
        for (size_t i = 0; i < out.size(); i += 900) Log("lua probe: %s", out.substr(i, 900).c_str());
    }
    return bits;
}

void RunChunk(Ctx* c, uint32_t L, const std::string& src) {
    std::string out;
    uint32_t status = Eval(c, L, src, out);
    for (size_t i = 0; i == 0 || i < out.size(); i += 900) Log("lua: status %u: %s", status, out.substr(i, 900).c_str());
    if (FILE* f = fopen("lua_out.txt", "w")) {
        fprintf(f, "%u\n%s\n", status, out.c_str());
        fclose(f);
    }
}
}  // namespace
}  // namespace native

using namespace native;

// lua_pcall(L, ...): remembers the Lua state the game tick's thread used last. The first state the game calls into
// is not always the one that lives on (running a chunk on it crashed in luaL_loadbuffer with a dead global state),
// and other threads' states are not ours to touch.
thread_local bool t_tick_thread = false;
std::atomic<uint32_t> g_tick_L{0};
extern "C" void Hook_LuaPcall(Ctx* c) {
    if (t_tick_thread) g_tick_L.store(R32(c->esp + 4), std::memory_order_relaxed);
}

namespace {
// A Lua 5.1 lua_State (32-bit): tt (byte 4) is LUA_TTHREAD, top +8, base +12, l_G +16.
bool StateLooksAlive(uint32_t L) {
    if (!L || (L & 3) || L >= 0xfff00000u) return false;
    if (R8(L + 4) != 8) return false;  // LUA_TTHREAD
    uint32_t top = R32(L + 8), base = R32(L + 12), g = R32(L + 16);
    return g && !(g & 3) && g < 0xfff00000u && top && base && top >= base;
}
// The main thread of L's global state: global_State.mainthread sits at +100 (float lua_Number, 8-byte TValue
// registry) or +112 (double); the right one points back to the same global state. 0 when neither does.
uint32_t MainThread(uint32_t L) {
    if (!StateLooksAlive(L)) return 0;
    uint32_t g = R32(L + 16);
    for (uint32_t off : {100u, 112u}) {
        uint32_t m = R32(g + off);
        if (StateLooksAlive(m) && R32(m + 16) == g) return m;
    }
    return 0;
}
}  // namespace

// Traffic density: the game's cap on moving ambient cars (0x1aa92ac, set by the city scripts through
// game.traffic:SetNumCars) and on parked ones (0x1aa92b0, SetNumStaticCars) are globals read by the spawner. Setting
// city_density (percent; default by game_detail: low 50, medium 75, high 100) scales them: whenever a script writes a
// new value (not the one written here last) it is taken as the original and scaled again.
static void ApplyCityDensity() {
#if defined(__ANDROID__)
    const int detail = SettingInt("game_detail", 0);
#elif M2_MOBILE  // iOS: low, as Android (iPhone 16 Pro Max driving in the city: 34-47 fps on medium, CPU-bound)
    const int detail = SettingInt("game_detail", 0);
#else
    const int detail = SettingInt("game_detail", -1);
#endif
    static const int kByDetail[3] = {50, 75, 100};
    static const int base = SettingInt("city_density", detail >= 0 && detail <= 2 ? kByDetail[detail] : 100);
    // the load governor (d3d9.cpp) thins the traffic while the frame rate is not held: level 2 three quarters of
    // the player's density, level 4 and up a half
    const int lvl = LoadLevel();
    const int pct = lvl >= 4 ? base / 2 : lvl >= 2 ? base * 3 / 4 : base;
    static int s_pct = 100;
    static uint32_t s_orig[2], s_set[2];
    static bool s_have[2];
    for (int i = 0; i < 2; ++i) {
        const uint32_t a = 0x1aa92acu + 4 * i, v = R32(a);
        const bool ours = s_have[i] && v == s_set[i];
        if (ours && pct == s_pct) continue;  // still our value at the current density
        if (!ours) {  // a script set a new cap (or the first look): that is the original
            if (pct >= 100) { s_have[i] = false; continue; }
            s_orig[i] = v;
        }
        s_set[i] = s_orig[i] * uint32_t(pct < 0 ? 0 : pct > 100 ? 100 : pct) / 100;
        s_have[i] = true;
        if (s_set[i] == v) continue;
        W32(a, s_set[i]);
        Log("city density %d%%: %s cars %u -> %u", pct, i ? "parked" : "moving", v, s_set[i]);
    }
    s_pct = pct;
}

// Draw distance below the PC's lowest. The geometry-detail setter (f_00b50100) ends in f_00b43d40(option 0x16, scale):
// the LOD distance scale, 1.0 at "low" (1.3 / 1.6 above). Setting lod_scale_pct (iOS default 70, 0 = leave the
// game's value) writes a smaller one after the game has set its own: fewer objects for the game's renderer to walk,
// which is where a phone's frame goes (render thread: 73% recompiled renderer code).
static std::atomic<uint32_t> g_video_options_this{0}, g_video_options_gen{0};
extern "C" void M2NoteVideoOptions(uint32_t self) {  // m2_imports.cpp Hook_SetGeometryDetail
    g_video_options_this.store(self, std::memory_order_relaxed);
    g_video_options_gen.fetch_add(1, std::memory_order_relaxed);
}
static void ApplyLodScale(Ctx* c) {
#if defined(__APPLE__) && M2_MOBILE
    static const int pct = SettingInt("lod_scale_pct", 70);
#else
    static const int pct = SettingInt("lod_scale_pct", 0);
#endif
    // The scale the player's settings give: lod_scale_pct, or the game's own for the geometry detail
    // (1.0 / 1.3 / 1.6 for low / medium / high). The load governor (d3d9.cpp) shortens it while the frame rate is
    // not held: level 3 to 85%, level 5 to 70% (never below 0.7).
    static const int detail = SettingInt("game_detail", 0);
    const int base = pct > 0 ? pct : detail >= 2 ? 160 : detail == 1 ? 130 : 100;
    const int lvl = LoadLevel();
    int want = lvl >= 5 ? base * 70 / 100 : lvl >= 3 ? base * 85 / 100 : base;
    if (want < 70 && base >= 70) want = 70;
    static int s_applied = -1;
    if (pct <= 0 && want == base && s_applied < 0) return;  // the game's own value, never changed
    static uint32_t done_gen = 0;
    static uint64_t wait_until = 0;
    const uint32_t gen = g_video_options_gen.load(std::memory_order_relaxed);
    const uint32_t self = g_video_options_this.load(std::memory_order_relaxed);
    if (!self || (gen == done_gen && want == s_applied)) return;
    const uint64_t frame = g_frames.load(std::memory_order_relaxed);
    if (gen != done_gen) {
        if (!wait_until) wait_until = frame + 30;  // after the setter (and the ones that follow it) have run
        if (frame < wait_until) return;
        wait_until = 0;
    }
    done_gen = gen;
    s_applied = want;
    const float scale = float(want) / 100.0f;
    uint32_t bits;
    memcpy(&bits, &scale, 4);
    GuestCallFrom(c, 0x00b43d40u, {0x16u, bits}, self);
    Log("video option LOD distance scale -> %.2f (setting lod_scale_pct, load level %d)", scale, lvl);
}

// ---- the game's HUD (the object at [0x1cba618]; +0x54 the action/message panel, +0x58 the radar) ----
// Found from the Lua bindings game.hud:ActionButtonsShow (0x899570) and RadarShow (0x8a44a0), which reach both
// through that global. Vtables tell a live object from a stale pointer.
namespace {
constexpr uint32_t kHudGlobal = 0x1cba618, kHudPanelVtbl = 0x195ccc0, kHudRadarVtbl = 0x195d104, kHudWidgetVtbl = 0x195c3ec;
bool GuestPtrOk(uint32_t p) { return p >= 0x10000u && !(p & 3) && p < 0xfff00000u; }
uint32_t HudPart(uint32_t off, uint32_t vtbl) {
    const uint32_t hud = R32(kHudGlobal);
    if (!GuestPtrOk(hud)) return 0;
    const uint32_t part = R32(hud + off);
    return GuestPtrOk(part) && R32(part) == vtbl ? part : 0;
}
// The HUD offers: 1024 an ACTION prompt (key E), 2048 an ENTER_CAR prompt (key F), 4096 a BREAK prompt, 8192 a CLIMB prompt
std::atomic<int> g_hud_bits{0};
}  // namespace

// The action prompts ("[E] Open the door", "[F] Get in"): the panel's update (0x8fc700) walks the player's available
// actions every frame and claims a prompt slot for each (0x843410); the slots are 0x18 bytes each from panel + 0x240
// (slots 21..34 in the game's numbering): byte +0 the prompt is shown, word +4 the control it names, dword +8 its text
// id. A slot nobody claimed in a frame is switched off by the same update, so byte +0 is the game's own "this action
// is on offer". The update gives each action kind a fixed slot pair and control (the control names are the exe's own,
// 0xb2e0c0): kind 0 -> slots 21/31, ACTION (14); kind 1 -> 22/32 and kind 4 -> 25, ENTER_CAR (16);
// kind 2 -> 23/33, BREAK (15; HIT_1 on a gamepad); kind 3 -> 24/34, CLIMB (9). Seen on the bench: slot 21 at a
// shop's door ("[E] Open the door"); the car kinds are read from the code only.
static void ReadHudActions() {
    const uint32_t panel = HudPart(0x54, kHudPanelVtbl);
    int bits = 0;
    uint32_t mask = 0;
    if (panel) {
        for (uint32_t i = 0; i < 14; ++i)
            if (R8(panel + 0x240 + i * 0x18) == 1) mask |= 1u << i;
        if (mask & ((1u << 0) | (1u << 10))) bits |= 1024;             // ACTION: use, open, take, talk, buy
        if (mask & ((1u << 1) | (1u << 11))) bits |= 2048;              // ENTER_CAR
        if ((mask & (1u << 4)) && R16(panel + 0x240 + 4 * 0x18 + 4) == 16) bits |= 2048;  // kind 4: ENTER_CAR on foot (CAR_EXIT, 40, in a car)
        if (mask & ((1u << 2) | (1u << 12))) bits |= 4096;             // BREAK: break in, kick
        if (mask & ((1u << 3) | (1u << 13))) bits |= 8192;             // CLIMB
    }
    g_hud_bits.store(bits, std::memory_order_relaxed);
    static uint32_t s_mask = 0;
    if (mask != s_mask) {
        std::string d;
        for (uint32_t i = 0; i < 14; ++i)
            if (mask & (1u << i)) {
                char b[80];
                const uint32_t r = panel + 0x240 + i * 0x18;
                snprintf(b, sizeof b, " slot %u (control %u, text %u)", 21 + i, R16(r + 4), R32(r + 8));
                d += b;
            }
        Log("hud actions: mask %04x, state bits %d:%s", mask, bits, d.empty() ? " none" : d.c_str());
        s_mask = mask;
    }
}

// A shop's menu (the bottom bar with the item, its price and EXIT / LOOK / BUY): C_ShopMenuManager, the object at
// [0x1ab5a2c] (vtable 0x18f54a0) that the Lua bindings game.shop:OpenShopMenu (0xacaec0) and CloseOpenedMenu
// (0xacafe0) call. Its state at +0x18 is 1 with no menu, 2 while OpenMenu (0x4ae200) builds one and 3 while it is on
// screen (+0x24 the menu); the game's own close (0x4b3350) tests for 2 or 3 the same way. The game is neither paused
// nor are the player's controls reported locked there. On the PC the menu is left with Backspace; Escape opens the
// pause menu over it.
namespace {
std::atomic<int> g_menu_bits{0};  // 16384 a shop menu is open
}
static void ReadShopMenu() {
    const uint32_t mgr = R32(0x1ab5a2cu);
    uint32_t state = 0;
    if (GuestPtrOk(mgr) && R32(mgr) == 0x18f54a0u) state = R32(mgr + 0x18);
    const int bits = state == 2 || state == 3 ? 16384 : 0;
    g_menu_bits.store(bits, std::memory_order_relaxed);
    static uint32_t s_state = 0;
    if (state != s_state) {
        if ((bits != 0) != (s_state == 2 || s_state == 3)) Log("shop menu: %s (manager state %u), state bit %d", bits ? "open" : "closed", state, bits);
        s_state = state;
    }
}

// Setting radar_corner: 0 the game's place (bottom right), 1 top left; radar_offset_x / radar_offset_y shift it from
// that corner (thousandths of the screen's width / height, to the right / down). The radar's widgets hang off one root widget
// (radar + 0xa0): position at +0x10 (screen fractions; the game sets it once from its layout's bottom-right anchor,
// layout + 0xc4), size +0x18, pivot +0x3c. The root is mirrored to the opposite corner and its render node updated
// by the game's own function (0x841380), whenever it sits at the game's place.
static void ApplyRadarCorner(Ctx* c) {
    static const int corner = SettingInt("radar_corner", 0);
    if (corner != 1) return;
    const uint32_t radar = HudPart(0x58, kHudRadarVtbl);
    if (!radar) return;
    const uint32_t root = R32(radar + 0xa0), layout = R32(radar + 4);
    if (!GuestPtrOk(root) || !GuestPtrOk(layout) || R32(root) != kHudWidgetVtbl) return;
    const float ax = RF32(layout + 0xc4), ay = RF32(layout + 0xc8);
    const float x = RF32(root + 0x10), y = RF32(root + 0x14);
    if (x != ax || y != ay) return;  // already moved (or not laid out by the game yet)
    const float w = RF32(root + 0x18), h = RF32(root + 0x1c), px = RF32(root + 0x3c), py = RF32(root + 0x40);
    if (!(w > 0.01f && w < 0.6f && h > 0.01f && h < 0.6f && ax > 0.5f && ax <= 1.0f && ay > 0.5f && ay <= 1.0f)) return;
    // the widget covers [x - px*w, x - px*w + w]: the same margin from the left/top edge as it had from the right/bottom
    static const float dx = float(SettingInt("radar_offset_x", 0)) / 1000.0f, dy = float(SettingInt("radar_offset_y", 0)) / 1000.0f;
    const float nx = 1.0f - ax + 2.0f * px * w - w + dx, ny = 1.0f - ay + 2.0f * py * h - h + dy;
    if (nx == ax && ny == ay) return;
    WF32(root + 0x10, nx);
    WF32(root + 0x14, ny);
    W32(root + 0x180, R32(root + 0x180) | 1u);
    GuestCallFrom(c, 0x841380u, {}, root);
    Log("radar: moved to the top left corner: (%.3f, %.3f) -> (%.3f, %.3f), size %.3f x %.3f", x, y, nx, ny, w, h);
}

// The speedometer (hud + 0x50, root widget at +0x30, the radar's widget class). Measured on the bench (1.2.7, pivot
// probe in a car): the widget is drawn centred at pos - (pivot - 0.5) * size, with pos at +0x10/+0x14, size +0x18/+0x1c
// and pivot +0x3c/+0x40, all in screen fractions / widget sizes. The game rewrites pos itself every frame (its
// slides and a car-dependent rest point: 0.919 and 0.800 seen in one drive), which is why 1.2.3-1.2.6, moving pos,
// logged a move and still drew it in the bottom right. So pos is left to the game and the pivot is set every frame
// from the current pos: drawn right of the radar, bottoms aligned. While the game hides it (+0x156 clear), the pivot
// puts it off the right edge, so it goes at once instead of sliding across the screen.
static void ApplySpeedometerPlace(Ctx* c) {
    static const int corner = SettingInt("radar_corner", 0);
    if (corner != 1) return;
    const uint32_t hud = R32(kHudGlobal);
    if (!GuestPtrOk(hud)) return;
    const uint32_t sp = R32(hud + 0x50);
    const uint32_t radar = HudPart(0x58, kHudRadarVtbl);
    if (!GuestPtrOk(sp) || !radar) return;
    const uint32_t root = R32(sp + 0x30), rroot = R32(radar + 0xa0);
    if (!GuestPtrOk(root) || R32(root) != kHudWidgetVtbl || !GuestPtrOk(rroot) || R32(rroot) != kHudWidgetVtbl) return;
    const float rx = RF32(rroot + 0x10), ry = RF32(rroot + 0x14);
    if (!(rx < 0.5f && ry < 0.5f)) return;  // the radar is not in the top left yet
    const float rw = RF32(rroot + 0x18), rh = RF32(rroot + 0x1c), rpx = RF32(rroot + 0x3c), rpy = RF32(rroot + 0x40);
    const float x = RF32(root + 0x10), y = RF32(root + 0x14), w = RF32(root + 0x18), h = RF32(root + 0x1c);
    if (!(w > 0.01f && w < 0.5f && h > 0.01f && h < 0.5f && rw > 0.01f && rw < 0.6f && rh > 0.01f && rh < 0.6f)) return;
    if (!(x > -2.0f && x < 3.0f && y > -2.0f && y < 3.0f)) return;
    static const float gap = float(SettingInt("speedo_gap", 6)) / 1000.0f;
    const float left = rx - rpx * rw + rw + gap, top = ry - rpy * rh + rh - h;  // right of the radar, bottoms aligned
    const bool shown = R8(root + 0x156) != 0;
    const float npx = shown ? (x - left) / w : (x - 1.5f) / w, npy = shown ? (y - top) / h : (y - 0.5f) / h;
    if (std::fabs(RF32(root + 0x3c) - npx) < 1e-4f && std::fabs(RF32(root + 0x40) - npy) < 1e-4f) return;
    WF32(root + 0x3c, npx);
    WF32(root + 0x40, npy);
    W32(root + 0x180, R32(root + 0x180) | 1u);
    GuestCallFrom(c, 0x841380u, {}, root);  // the render node
    static int n = 0;
    if (shown && n++ < 3) Log("speedometer: drawn right of the radar at left %.3f top %.3f (pos %.3f, %.3f, pivot %.3f, %.3f, size %.3f x %.3f)", left, top, x, y, npx, npy, w, h);
}

// ---- the map screen (class built by 0x4fb360, opened through MapScreen). Its method 0x503a30 runs every frame
// while the map is open and never otherwise (counted on the bench: 60 of 60 frames with the map, none in the pause
// menu or in play). It is called through the screen's vtable, so RecompOverride reaches it: the frame it last ran
// gives the state bit 131072, for the touch overlay's map gestures (drag pans, pinch zooms, tap sets a marker).
namespace {
constexpr uint32_t kMapUpdate = 0x503a30;
RecompFn g_map_update = nullptr;
std::atomic<uint64_t> g_map_frame{0};
void MapUpdate(Ctx* c) {
    g_map_frame.store(g_frames.load(std::memory_order_relaxed) + 1, std::memory_order_relaxed);
    g_map_update(c);
}
}  // namespace

void native::InstallMapWatch() {
    g_map_update = RecompOverride(kMapUpdate, MapUpdate);
    if (!g_map_update) Log("map: 0x%08x is not a recompiled function; no map gestures", kMapUpdate);
}
int MapBits() {  // 131072 while the map screen is open
    const uint64_t f = g_map_frame.load(std::memory_order_relaxed);
    return f && g_frames.load(std::memory_order_relaxed) < f + 10 ? 131072 : 0;
}

// The main thread's game tick: no Lua on the stack here, so a chunk can run on the main state.
extern "C" void Hook_GameTick(Ctx* c) {
    t_tick_thread = true;
    uint64_t frame = g_frames.load(std::memory_order_relaxed);
    if (!t_inside) {
        t_inside = true;
        ApplyLodScale(c);
        ApplySpeedometerPlace(c);  // every frame: the game restarts its wobble every few frames
        t_inside = false;
    }
    if (frame < g_next_check || t_inside) return;
    g_next_check = frame + 4;  // the touch controls follow the game within a few frames
    ApplyCityDensity();
    ModCutAutostart();  // the launcher's Free Ride button: through the menus (m2_mod_cut.cpp), only when asked
    ReadHudActions();
    ReadShopMenu();
    t_inside = true;
    ApplyRadarCorner(c);
    ApplyAutoAim();
    t_inside = false;
    // The game runs several Lua states from this thread in turn. Each main thread seen is a candidate once it has
    // existed ~10 s; the one whose chunk finds a player is used from then on, while it stays alive.
    struct Cand {
        uint32_t L;
        uint64_t since;
    };
    static Cand s_cands[8];
    static int s_ncand = 0, s_next_slot = 0;
    static uint32_t s_good = 0;
    uint32_t L = MainThread(g_tick_L.load(std::memory_order_relaxed));
    if (L) {
        bool known = false;
        for (int i = 0; i < s_ncand; ++i) known |= s_cands[i].L == L;
        if (!known) {
            int slot = s_ncand < 8 ? s_ncand++ : (s_next_slot++ & 7);
            s_cands[slot] = {L, frame};
            Log("lua: main state %08x (candidate %d)", L, slot);
        }
    }
    if (s_good && MainThread(s_good) != s_good) {
        Log("lua: state %08x gone", s_good);
        s_good = 0;
    }
    static const bool s_touch_state = SettingInt("touch_state", 1) != 0;  // 0: the controls never ask the game
    if (s_touch_state && !s_good) {
        t_inside = true;
        for (int i = 0; i < s_ncand && !s_good; ++i) {
            const Cand& k = s_cands[i];
            if (frame - k.since < 300 || MainThread(k.L) != k.L) continue;
            if (UpdateState(c, k.L, false) & 1) {
                s_good = k.L;
                Log("lua: player found in state %08x", s_good);
            }
        }
        t_inside = false;
    }
    if (!s_good) {
        g_state.store(0, std::memory_order_relaxed);
        return;
    }
    g_L = s_good;
    if (s_touch_state) {
        t_inside = true;
        UpdateState(c, g_L);
        t_inside = false;
    }
    t_inside = true;
    ModCutTick(c, g_L);  // optional mod (m2_mod_cut.cpp): nothing unless mod_cut_content = 1
    t_inside = false;
    FILE* f = fopen("lua_cmd.lua", "r");
    if (!f) return;
    std::string src;
    char tmp[4096];
    for (size_t n; (n = fread(tmp, 1, sizeof tmp, f)) > 0;) src.append(tmp, n);
    fclose(f);
    unlink("lua_cmd.lua");
    t_inside = true;
    RunChunk(c, g_L, src);
    t_inside = false;
}

namespace native {
extern std::atomic<int> g_movies_open, g_menu_videos_open;
int GameStateBits() {  // as nativeGameState: 1 player, 2 vehicle, 4 movie, 8 known; 16 a menu background plays;
                       // 32 the game is paused (its clock stopped, or its tick stopped reading the state)
                       // 64 controls locked, 128 in cover, 256 unarmed, 512 fist fight (UpdateState); on foot the HUD's
                       // prompts (ReadHudActions): 1024 ACTION (key E), 2048 ENTER_CAR (key F), 4096 BREAK, 8192 CLIMB
    int st = g_state.load(std::memory_order_relaxed);
    const uint64_t f = g_frames.load(std::memory_order_relaxed), sf = g_state_frame.load(std::memory_order_relaxed);
    if ((st & 1) && sf && f > sf + 30) st |= 32;
    if ((st & 1) && !(st & (2 | 32 | 64))) st |= g_hud_bits.load(std::memory_order_relaxed);  // on foot, playing
    if (st & 1) st |= g_menu_bits.load(std::memory_order_relaxed);  // 16384: a shop menu is open (also under the pause menu)
    if (st & 1) st |= LockpickBits();  // 65536: the player picks a lock (W / S, E, Backspace)
    st |= MapBits();  // 131072: the map screen is open (drag pans, pinch zooms, tap sets a marker)
    {  // every change of player / car / paused / locked into the log: the overlay switches its controls on these
        static std::atomic<int> s_last{-1};  // also called from the debug console's thread
        const int k = st & (1 | 2 | 32 | 64);
        const int prev = s_last.exchange(k, std::memory_order_relaxed);
        if (prev != k && prev >= 0) Log("state bits: player %d car %d paused %d locked %d", k & 1, (k >> 1) & 1, (k >> 5) & 1, (k >> 6) & 1);
    }
    return st | (g_movies_open.load(std::memory_order_relaxed) > 0 ? 4 : 0) |
           (g_menu_videos_open.load(std::memory_order_relaxed) > 0 ? 16 : 0);
}
}

#ifdef __ANDROID__
#include <jni.h>
// Bits for TouchControls: 1 a player exists, 2 in a vehicle, 4 a movie plays, 8 the player state is known.
extern "C" JNIEXPORT jint JNICALL Java_com_mafia2re_game_TouchControls_nativeGameState(JNIEnv*, jclass) {
    return native::g_state.load(std::memory_order_relaxed) | (native::g_movies_open.load(std::memory_order_relaxed) > 0 ? 4 : 0);
}
#endif

// ---- wide_view: cutscenes over the whole frame ----
// Past 16:9 the game is Hor+ by itself (0x10e92f0 widens the FOV by aspect / (16/9)), but in a cutscene it covers
// the sides with two black bars down to 16:9: the cutscene view's per-frame update (0x1151db0, slot 30 of the vtable
// 0x1908198; its tail 0x114e4e0 calls 0x10ec810(16/9)) shows them while its window (view + 0x1c) has flag 0x20 at
// + 0x10, and hides them otherwise. The scene behind the bars is rendered anyway. With wide_view = 1 the flag is
// cleared before each update; wide_cutscenes = 0 keeps the bars (cutscenes are staged for 16:9).
namespace native {
namespace {
constexpr uint32_t kCutsceneViewVtbl = 0x1908198, kCutsceneViewUpdate = 0x1151db0;
RecompFn g_cutscene_view_update = nullptr;

void WideCutsceneViewUpdate(Ctx* c) {
    const uint32_t view = c->ecx;
    if (GuestPtrOk(view) && R32(view) == kCutsceneViewVtbl) {
        const uint32_t window = R32(view + 0x1c);
        if (GuestPtrOk(window)) {
            const uint32_t flags = R32(window + 0x10);
            if (flags & 0x20u) W32(window + 0x10, flags & ~0x20u);
        }
    }
    g_cutscene_view_update(c);
}
}  // namespace

void InstallWideView() {
    if (!SettingInt("wide_view", 0) || !SettingInt("wide_cutscenes", 1)) return;
    g_cutscene_view_update = RecompOverride(kCutsceneViewUpdate, WideCutsceneViewUpdate);
    if (!g_cutscene_view_update) {
        Log("wide_view: 0x%08x is not a recompiled function; cutscenes keep their 16:9 bars", kCutsceneViewUpdate);
        return;
    }
    Log("wide_view: cutscenes without the 16:9 bars");
}

// ---- lockpicking: a door's lock component (door + 0x2f4) keeps its state at +8; 4 is "being picked" (the Lua
// binding door:IsLockpicking, 0xd76380 -> 0x44a390, tests exactly that). Every change goes through the setter
// 0x4eff00 (thiscall, the new state on the stack; door:StartLockpick reaches it through 0x4effe0 with 4). The pin
// minigame on screen is played with W / S, E fixes the pin, Backspace gives up. All its callers call it directly,
// so it is an entry hook of the recompiled code (tools/recomp/game.py PRE_HOOKS), not a RecompOverride (that one
// replaces indirect calls only and never fired: no lockpick buttons in 1.1.2-1.2.1).
std::atomic<uint32_t> g_lockpick_comp{0};

// Other locks (cars) go through their own code but raise the same script events, LOCKPICK_START (0xd001f) and
// LOCKPICK_END (0xd0020): the senders 0x940410 / 0x940510 (start) and 0x940490 / 0x940580 (end) are entry hooks
// too (they send only when [this + 0x10] is set). The flag ends with the END event, or after 3 minutes as a guard.
std::atomic<uint64_t> g_lockpick_evt_until{0};  // frame number until which the event flag holds (0: off)

int LockpickBits() {  // 65536 while the player picks a lock
    const uint32_t comp = g_lockpick_comp.load(std::memory_order_relaxed);
    if (comp && GuestPtrOk(comp) && R32(comp + 8) == 4) return 65536;
    const uint64_t until = g_lockpick_evt_until.load(std::memory_order_relaxed);
    return until && g_frames.load(std::memory_order_relaxed) < until ? 65536 : 0;
}
}  // namespace native

// Entry of the lock state setter 0x4eff00: the state is not written yet, LockpickBits reads it later.
extern "C" void Hook_LockSetState(Ctx* c) {
    const uint32_t comp = c->ecx, st = R32(c->esp + 4);
    const uint32_t cur = native::g_lockpick_comp.load(std::memory_order_relaxed);
    if (st == 4) {
        native::g_lockpick_comp.store(comp, std::memory_order_relaxed);
        native::Log("lockpick: started on lock %08x", comp);
    } else if (cur == comp) {
        native::g_lockpick_comp.store(0, std::memory_order_relaxed);
        native::Log("lockpick: lock %08x left the minigame (state %u)", comp, st);
    }
}

// LOCKPICK_START / LOCKPICK_END senders of the other locks (cars).
extern "C" void Hook_LockpickEvtStart(Ctx* c) {
    if (!R8(c->ecx + 0x10)) return;
    native::g_lockpick_evt_until.store(native::g_frames.load(std::memory_order_relaxed) + 60 * 180, std::memory_order_relaxed);
    native::Log("lockpick: LOCKPICK_START event (sender %08x)", c->ecx);
}
extern "C" void Hook_LockpickEvtEnd(Ctx* c) {
    if (!R8(c->ecx + 0x10)) return;
    native::g_lockpick_evt_until.store(0, std::memory_order_relaxed);
    native::Log("lockpick: LOCKPICK_END event (sender %08x)", c->ecx);
}
