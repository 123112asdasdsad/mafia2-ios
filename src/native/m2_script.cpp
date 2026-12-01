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
if ok and o ~= nil and o ~= p then return "3|" .. tostring(o) .. ts end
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
    const std::string clock = tpos == std::string::npos ? std::string() : out.substr(tpos + 3);
    static std::string s_clock;
    static uint64_t s_clock_frame = 0;
    if (clock != s_clock) {
        s_clock = clock;
        s_clock_frame = frame;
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
    static const int pct = SettingInt("city_density", detail >= 0 && detail <= 2 ? kByDetail[detail] : 100);
    if (pct >= 100) return;
    static uint32_t s_orig[2], s_set[2];
    for (int i = 0; i < 2; ++i) {
        const uint32_t a = 0x1aa92acu + 4 * i, v = R32(a);
        if (v == s_set[i]) continue;  // still our value (or 0 before the first script call)
        s_orig[i] = v;
        s_set[i] = v * uint32_t(pct < 0 ? 0 : pct) / 100;
        W32(a, s_set[i]);
        Log("city density %d%%: %s cars %u -> %u", pct, i ? "parked" : "moving", v, s_set[i]);
    }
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
    if (pct <= 0) return;
    static uint32_t done_gen = 0;
    static uint64_t wait_until = 0;
    const uint32_t gen = g_video_options_gen.load(std::memory_order_relaxed);
    const uint32_t self = g_video_options_this.load(std::memory_order_relaxed);
    if (!self || gen == done_gen) return;
    const uint64_t frame = g_frames.load(std::memory_order_relaxed);
    if (!wait_until) wait_until = frame + 30;  // after the setter (and the ones that follow it) have run
    if (frame < wait_until) return;
    wait_until = 0;
    done_gen = gen;
    const float scale = float(pct) / 100.0f;
    uint32_t bits;
    memcpy(&bits, &scale, 4);
    GuestCallFrom(c, 0x00b43d40u, {0x16u, bits}, self);
    Log("video option LOD distance scale -> %.2f (setting lod_scale_pct)", scale);
}

// The main thread's game tick: no Lua on the stack here, so a chunk can run on the main state.
extern "C" void Hook_GameTick(Ctx* c) {
    t_tick_thread = true;
    uint64_t frame = g_frames.load(std::memory_order_relaxed);
    if (!t_inside) {
        t_inside = true;
        ApplyLodScale(c);
        t_inside = false;
    }
    if (frame < g_next_check || t_inside) return;
    g_next_check = frame + 4;  // the touch controls follow the game within a few frames
    ApplyCityDensity();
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
    int st = g_state.load(std::memory_order_relaxed);
    const uint64_t f = g_frames.load(std::memory_order_relaxed), sf = g_state_frame.load(std::memory_order_relaxed);
    if ((st & 1) && sf && f > sf + 30) st |= 32;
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
