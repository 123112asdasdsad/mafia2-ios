// Optional mod "cut content" (setting mod_cut_content, off by default): brings back pieces of Mafia II that the game's
// own files still hold but that no menu reaches. Nothing in the game files is changed; with the setting at 0 this file
// installs nothing and runs nothing, and the game plays exactly as without it.
//
//   mod_cut_freeride = 1  New Game starts the cut Free Ride instead of chapter 1. The game's own GameDirector
//                         (missionscript game_director.sds, TempQuestStarter) still has it as "gamePart0": stream-map
//                         preset free_area_state, $50 000, quest freerideMain -> stream line freeraid_main
//                         (missionscript/freeraid_main.sds, scripts/missions/FreerideMain/FreerideScript.lua): summer
//                         city, free-ride weather, Derek/Charlie/Brusky open, a garage of every car. It starts when the
//                         game's mission number is 0; New Game passes 1, so the start call gets 0 instead.
//   mod_cut_autostart = 1 the launcher's Free Ride button: the game goes straight into the free ride, its menus walked
//                         by key presses (ModCutAutostart), in a profile of its own (userdata_dir set by the
//                         launcher) so the story's Continue save is never touched.
//   mod_cut_outfit = NAME A player model no shop or mission uses, put on once the player is on foot after a load:
//                         Rags to Riches suits RTRD1 RTRD2 RTRH RTRKSL RTRL1 RTRL2 RTRPRA RTRVEZ (player/rtr*.sds) and
//                         Joe as the player: JOED1 JOED2 JOEL1 JOEL2 JOEH JOEKSL JOEPRA; Vito VITTEL_KAB
//                         VITUKL_KN. Only names checked on the bench are accepted
//                         (VITNAH_T, for one, crashes the game: its model data is incomplete).
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>

#include <SDL2/SDL.h>

#include "guest.h"

namespace native {
extern std::atomic<uint64_t> g_frames;
int GameStateBits();

namespace {
// Lua 5.1 in mafia2.exe, as in m2_script.cpp.
constexpr uint32_t kGetTop = 0x5d2800, kSetTop = 0x5d2820, kToLString = 0x5d3060, kLoadBuffer = 0x5d5bd0, kPCall = 0x5d3f80;
constexpr uint32_t kBufSize = 1 << 14;

// The game's start-a-game dispatcher (vtable 0x18f6c2c): (kind, missionNumber, missionPart, gameName, x); kinds 0 and
// 3 pass the numbers on to 0x450b30, which writes them into the datastore that TempQuestStarter reads.
constexpr uint32_t kStartGame = 0x476250;

bool On() {
    static const bool on = SettingInt("mod_cut_content", 0) != 0;
    return on;
}

const char* const kOutfits[] = {"RTRD1", "RTRD2", "RTRH", "RTRKSL", "RTRL1", "RTRL2", "RTRPRA", "RTRVEZ",
                                "JOED1", "JOEL1", "JOEH", "JOEPRA", "JOED2", "JOEL2", "JOEKSL", "VITTEL_KAB", "VITUKL_KN"};

std::string Outfit() {
    std::string want = Setting("mod_cut_outfit", "");
    for (char& ch : want) ch = char(toupper((unsigned char)ch));
    for (const char* o : kOutfits)
        if (want == o) return want;
    if (!want.empty() && want != "0" && want != "NONE") Log("mod_cut: outfit %s is not one of the checked ones, ignored", want.c_str());
    return std::string();
}

uint32_t Eval(Ctx* c, uint32_t L, const std::string& src, std::string& out) {
    static uint32_t buf = HeapAlloc(kBufSize);
    if (src.size() >= kBufSize - 16) return 1;
    memcpy(G(buf), src.data(), src.size());
    memcpy(G(buf + kBufSize - 16), "=mod_cut", 9);
    uint32_t top = GuestCallFrom(c, kGetTop, {L});
    uint32_t status = GuestCallFrom(c, kLoadBuffer, {L, buf, uint32_t(src.size()), buf + kBufSize - 16, 0});
    if (status == 0) status = GuestCallFrom(c, kPCall, {L, 0, 1, 0});
    uint32_t s = GuestCallFrom(c, kToLString, {L, 0xffffffffu, 0});
    out = s ? Str(s) : "";
    GuestCallFrom(c, kSetTop, {L, top});
    return status;
}

RecompFn g_start_game = nullptr;
void StartGame(Ctx* c) {
    const uint32_t kind = R32(c->esp + 4), mission = R32(c->esp + 8), part = R32(c->esp + 12), name = R32(c->esp + 16);
    const char* game = name ? Str(name) : "";
    Log("mod_cut: start game kind %u mission %u part %u game %s", kind, mission, part, game ? game : "");
    static const bool freeride = SettingInt("mod_cut_freeride", 0) != 0;
    if (freeride && (kind == 0 || kind == 3) && mission == 1 && part <= 1) {
        W32(c->esp + 8, 0);  // gamePart0: the cut Free Ride
        Log("mod_cut: New Game -> the cut Free Ride (mission number 0)");
    }
    g_start_game(c);
}
}  // namespace

void InstallModCut() {
    if (!On()) return;
    g_start_game = RecompOverride(kStartGame, StartGame);
    Log("mod_cut: on (free ride %d, outfit %s)%s", SettingInt("mod_cut_freeride", 0), Outfit().c_str(),
        g_start_game ? "" : "; the game-start call is not a recompiled function, free ride unavailable");
}

// Bench research only (setting mod_cut_dump = <text>): every allocated guest block that holds <text> is written to
// mod_cut_dump_<n>.bin, to read the game's own tables once they are loaded and decrypted (tables.sds is encrypted).
void DumpBlocksWith(const std::string& text) {
    int n = 0;
    for (uint64_t a = 0x10000; a < (1ull << 32) && n < 16;) {
        uint32_t start = 0, end = 0;
        const int kind = GuestRegionInfo(uint32_t(a), &start, &end);
        const uint64_t e = end > start ? end : (1ull << 32);
        if (kind == 1) {
            const char* p = Ptr<char>(start);
            if (memmem(p, size_t(e - start), text.c_str(), text.size() + 1)) {
                char name[64];
                snprintf(name, sizeof name, "mod_cut_dump_%d.bin", n++);
                if (FILE* f = fopen(name, "wb")) {
                    fwrite(p, 1, size_t(e - start), f);
                    fclose(f);
                }
                Log("mod_cut: dump %s: block %08x-%08x", name, start, uint32_t(e));
            }
        }
        a = e > a ? e : a + 0x1000;
    }
    Log("mod_cut: dump done, %d blocks with %s", n, text.c_str());
}

// The launcher's Free Ride button (setting mod_cut_autostart): from the title screen to the free ride without the
// player touching the menus. Driven by what is on screen, not by a clock (a phone loads slower than the bench):
//   no menu background yet (the title's "press any key")  Enter every 2.5 s
//   the main menu's background video plays (bit 16)       Enter 1.5 s after it appears, then every 2 s: История
//                                                         (selected first), then in the free-ride profile either the
//                                                         difficulty (Средний preselected: a New Game) or История's
//                                                         list with Продолжить first (the free ride's own save)
//   the background stops (the loading screen) or a player  done
// At most 8 presses in all; a movie playing (bit 4) holds them. The New Game itself becomes the free ride in
// StartGame above (mod_cut_freeride).
void InjectKey(SDL_Scancode sc, bool down);  // input.cpp
void ModCutAutostart() {
    static const bool on = On() && SettingInt("mod_cut_autostart", 0) != 0;
    if (!on) return;
    static bool done = false;
    if (done) return;
    using clk = std::chrono::steady_clock;
    static clk::time_point next{}, menu_since{}, key_up{};
    static int presses = 0;
    static bool menu_seen = false, key_down = false;
    const clk::time_point now = clk::now();
    if (key_down && now >= key_up) { InjectKey(SDL_SCANCODE_RETURN, false); key_down = false; }
    const int st = GameStateBits();
    if (st & 1) { done = true; Log("mod_cut: autostart: in the game after %d presses", presses); return; }
    if (st & 4) return;  // a movie (the logos): wait
    const bool menu = (st & 16) != 0;
    if (menu && !menu_seen) { menu_seen = true; menu_since = now; next = now + std::chrono::milliseconds(1500); }
    if (!menu && menu_seen) {  // the menu went away: loading
        done = true;
        Log("mod_cut: autostart: the menu closed after %d presses (loading)", presses);
        return;
    }
    if (presses >= 8 || key_down || now < next) return;
    if (next == clk::time_point{}) { next = now + std::chrono::milliseconds(2500); return; }  // first sight of the title
    InjectKey(SDL_SCANCODE_RETURN, true);
    key_down = true;
    key_up = now + std::chrono::milliseconds(150);
    ++presses;
    next = now + std::chrono::milliseconds(menu ? 2000 : 2500);
    Log("mod_cut: autostart: Enter %d (%s)", presses, menu ? "main menu" : "title");
}

// From the game tick once the Lua state with the player is known (m2_script.cpp), once per state (a new game or a
// load makes a new one): the free ride's loading screen, then the outfit.
void ModCutTick(Ctx* c, uint32_t L) {
    if (!On() || !L) return;
    static uint32_t s_ride_L = 0, s_outfit_L = 0;
    static uint64_t s_since = 0;
    const uint64_t frame = g_frames.load(std::memory_order_relaxed);
    const int st = GameStateBits();
    if (!(st & 1)) {
        s_since = 0;
        return;
    }
    if (!s_since) s_since = frame;
    std::string out;
    // The cut Free Ride never ends its loading screen: game part 0 has fadeIn = false and FreerideScript neither calls
    // game.game:LodingFinishedNotify (chapter 1's M01Main does) nor fades in (TempQuestStarter does that for the
    // parts with fadeIn = true: SoundFadeIn + hud:FaderFadeIn, 1000 ms). Bench: without the fade-in the picture
    // stays black with the loading hints while the game runs underneath. Mission number 0 is only ever the free ride;
    // a save made in it comes back the same way.
    if (s_ride_L != L && frame - s_since > 180) {
        s_ride_L = L;
        uint32_t status = Eval(c, L, "if game.datastore:GetNumber(\"missionNumber\") ~= 0 then return \"story\" end "
                                     "game.game:LodingFinishedNotify() game.game:SoundFadeIn(1000) game.hud:FaderFadeIn(1000) "
                                     "return \"free ride: loading finished, faded in\"", out);
        Log("mod_cut: %u %s", status, out.c_str());
    }
    static bool s_dumped = false;
    if (!s_dumped && frame - s_since > 600) {
        s_dumped = true;
        const std::string text = Setting("mod_cut_dump", "");
        if (!text.empty()) DumpBlocksWith(text);
    }
    static const std::string outfit = Outfit();
    if (outfit.empty() || s_outfit_L == L) return;
    // On foot, playing, controls free: 1 player, not 2 car, 4 movie, 32 paused, 64 locked; two seconds of it.
    static uint64_t s_free_since = 0;
    if ((st & (1 | 2 | 4 | 32 | 64)) != 1) {
        s_free_since = 0;
        return;
    }
    if (!s_free_since) s_free_since = frame;
    if (frame - s_free_since < 120) return;
    uint32_t status = Eval(c, L, "local ok, e = pcall(game.game.ChangePlayerModel, game.game, \"" + outfit +
                                     "\", 0) return tostring(ok) .. \" \" .. tostring(e)", out);
    Log("mod_cut: outfit %s: status %u %s", outfit.c_str(), status, out.c_str());
    s_outfit_L = L;
}
}  // namespace native
