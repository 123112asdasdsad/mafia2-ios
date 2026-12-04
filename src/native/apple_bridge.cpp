// The C interface between the native host and the Swift/UIKit side of the iOS app (apple/ios): what the Android build
// does through JNI (TouchControls, GameSurface) - touch controls feeding keys and the mouse, the game state that picks
// which controls show, the frame rate, and pausing presents while the app is in the background.
//
// Input goes through SDL's event queue (SDL_PushEvent), the path the Android activity's onNativeKeyDown/onNativeMouse
// take too: the game's message pump picks it up with everything else, on its own thread.
#ifdef __APPLE__
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>

#include "guest.h"

// SDL's own keyboard entry point (SDL_keyboard_c.h), the one its platform backends and Android's onNativeKeyDown use.
extern "C" int SDL_SendKeyboardKey(Uint8 state, SDL_Scancode scancode);

namespace native {
extern std::atomic<float> g_fps;
std::string StatsText();  // d3d9.cpp
#if !TARGET_OS_IPHONE
extern "C" void m2_macos_stats_overlay(void* ns_window);  // apple_overlay.mm
#endif
extern std::mutex g_present_mutex;
extern bool g_surface_gone;
extern SDL_Window* g_sdl_window;
int GameStateBits();  // m2_script.cpp
void SetAudioPaused(bool paused);  // dsound.cpp
extern std::atomic<int> g_fps_cap;  // d3d9.cpp
void TouchCursor(float x, float y);         // input.cpp
void TouchMouseButton(int button, bool down);
void TouchLook(int dx, int dy);
void CursorUnknown();
void TouchCursorBy(float dx, float dy);
void TouchTap(float x, float y);
void TouchWheel(int steps);
void TouchToGame();
void TouchReleaseAll();
std::string ArenaUsage();
}  // namespace native

using namespace native;

extern "C" {

// ---- Swift side (apple/ios/MafiaII/ShellHooks.swift). Weak defaults here, so macOS builds and tests link without
// it; the app's strong definitions replace them (Mach-O has no weak undefined symbols without -U). ----
__attribute__((weak)) void m2_ios_window_created(void* ui_window, void* ui_view) {
    (void)ui_window;
    (void)ui_view;
}
__attribute__((weak)) const char* m2_ios_shell_credit(void) { return nullptr; }
// A blocking message box (ShellHooks.swift); 0 when the shell cannot show one (then SDL's is used).
__attribute__((weak)) int m2_ios_show_message(const char* title, const char* text) {
    (void)title;
    (void)text;
    return 0;
}
// The game language (ShellHooks.swift): 0 Russian (pc/sds_ru), 1 English (pc/sds_en), -1 not asked.
__attribute__((weak)) int m2_ios_choose_language(void) { return -1; }
// The import screen (GameImport.swift): 1 when the game files were imported.
__attribute__((weak)) int m2_ios_import_game(const char* game_dir) {
    (void)game_dir;
    return 0;
}

// ---- called by Swift ----
float m2_fps(void) { return g_fps.load(std::memory_order_relaxed); }

// The statistics panel's text (d3d9.cpp StatsFrame; empty until the first second has passed, or with stats = 0).
int m2_stats_text(char* buf, int size) {
    if (!buf || size <= 0) return 0;
    std::string t = StatsText();
    if (!t.empty()) {  // the load governor's level (d3d9.cpp LoadGovernor): 0 = the player's settings
        const int lvl = native::LoadLevel();
        if (lvl > 0) t += "   load -" + std::to_string(lvl);
    }
    snprintf(buf, size_t(size), "%s", t.c_str());
    return int(t.size());
}

// Bits: 1 a player exists, 2 in a vehicle, 4 a movie plays, 8 the player state is known, 16 a menu background plays.
int m2_game_state(void) { return GameStateBits(); }

void m2_surface_gone(void) {  // waits for a present in flight, then holds presents back
    {
        std::lock_guard<std::mutex> lock(g_present_mutex);
        if (g_surface_gone) return;
        g_surface_gone = true;
    }
    native::SetAudioPaused(true);
}
void m2_surface_ready(void) {
    {
        std::lock_guard<std::mutex> lock(g_present_mutex);
        if (!g_surface_gone) return;
        g_surface_gone = false;
    }
    native::SetAudioPaused(false);
}

static uint32_t WindowId() { return g_sdl_window ? SDL_GetWindowID(g_sdl_window) : 0; }

// A key by SDL scancode, as a keyboard would send it: through SDL's keyboard, so its key state (what DirectInput
// reads: dinput.cpp DikDown) follows too. A pushed SDL_KEYDOWN event only made the window message, and the game,
// which reads the keys through DirectInput, never saw the touch buttons.
void m2_key(int scancode, int down) {
    SDL_SendKeyboardKey(down ? SDL_PRESSED : SDL_RELEASED, SDL_Scancode(scancode));
}

// The finger as the menu cursor (window points), its button, and camera deltas: input.cpp TouchCursor & co.
void m2_touch_cursor(float x, float y) { native::TouchCursor(x, y); }
void m2_touch_button(int button, int down) { native::TouchMouseButton(button, down != 0); }
void m2_look(float dx, float dy) {
    static float rest_x = 0, rest_y = 0;
    dx += rest_x;
    dy += rest_y;
    int ix = int(dx), iy = int(dy);
    rest_x = dx - float(ix);
    rest_y = dy - float(iy);
    if (ix || iy) native::TouchLook(ix, iy);
}
void m2_cursor_unknown(void) { native::CursorUnknown(); }
void m2_cursor_by(float dx, float dy) { native::TouchCursorBy(dx, dy); }
void m2_tap(float x, float y) { native::TouchTap(x, y); }
void m2_wheel(int steps) { native::TouchWheel(steps); }
// A line from the Swift side (the touch overlay) into the game's log.
void m2_log(const char* line) { native::Log("%s", line); }
// Whether SDL holds a key down (what DirectInput reads): the overlay re-asserts or lets go of its keys when the two
// disagree (SDL clears every key when the window loses focus: a banner, Control Center, the app switcher).
int m2_key_state(int scancode) {
    int n = 0;
    const Uint8* st = SDL_GetKeyboardState(&n);
    return scancode >= 0 && scancode < n && st[scancode] ? 1 : 0;
}
// Back to play from a menu or the map: cursor moves still queued would turn the camera.
void m2_input_to_game(void) { native::TouchToGame(); }
// Everything up: keys, mouse buttons, queued motion (the app goes inactive, a touch was lost).
void m2_release_all(void) { native::TouchReleaseAll(); }
void m2_fps_cap(int fps) {
    if (native::g_fps_cap.exchange(fps) != fps) native::Log("fps: thermal cap %d", fps);
}

// (The earlier key path, kept for reference: an event SDL's key state does not see.)
[[maybe_unused]] static void PushKeyEvent(int scancode, int down) {
    SDL_Event e{};
    e.type = down ? SDL_KEYDOWN : SDL_KEYUP;
    e.key.windowID = WindowId();
    e.key.state = down ? SDL_PRESSED : SDL_RELEASED;
    e.key.keysym.scancode = SDL_Scancode(scancode);
    e.key.keysym.sym = SDL_GetKeyFromScancode(SDL_Scancode(scancode));
    SDL_PushEvent(&e);
}

// Mouse in window points: absolute (menus: the cursor goes where the finger is) or relative (the camera).
void m2_mouse_move(float x, float y, int relative) {
    static float rest_x = 0, rest_y = 0;  // SDL takes whole points: carry the fractions
    SDL_Event e{};
    e.type = SDL_MOUSEMOTION;
    e.motion.windowID = WindowId();
    if (relative) {
        x += rest_x;
        y += rest_y;
        int ix = int(x), iy = int(y);
        rest_x = x - float(ix);
        rest_y = y - float(iy);
        if (!ix && !iy) return;
        int w = 0, h = 0;
        if (g_sdl_window) SDL_GetWindowSize(g_sdl_window, &w, &h);
        e.motion.x = w / 2;
        e.motion.y = h / 2;
        e.motion.xrel = ix;
        e.motion.yrel = iy;
    } else {
        static int last_x = 0, last_y = 0;
        e.motion.x = int(x);
        e.motion.y = int(y);
        e.motion.xrel = e.motion.x - last_x;
        e.motion.yrel = e.motion.y - last_y;
        last_x = e.motion.x;
        last_y = e.motion.y;
    }
    SDL_PushEvent(&e);
}

// button: 1 left, 2 middle, 3 right (SDL_BUTTON_*).
void m2_mouse_button(int button, int down, float x, float y) {
    SDL_Event e{};
    e.type = down ? SDL_MOUSEBUTTONDOWN : SDL_MOUSEBUTTONUP;
    e.button.windowID = WindowId();
    e.button.button = uint8_t(button);
    e.button.state = down ? SDL_PRESSED : SDL_RELEASED;
    e.button.clicks = 1;
    e.button.x = int(x);
    e.button.y = int(y);
    SDL_PushEvent(&e);
}

}  // extern "C"

namespace native {

// The credit the shell hands over (the Android build gets it from SetupActivity through the environment).
void AppleShellCredit() {
    if (const char* credit = m2_ios_shell_credit()) setenv("MAFIA2RE_CREDIT", credit, 1);
}

// iOS keeps no GPU work in the background: hold presents back while the app is not active, as GameSurface does on
// Android when its surface goes away. SDL sends these synchronously from the app delegate's callbacks.
static int AppEvents(void*, SDL_Event* e) {
    switch (e->type) {
        case SDL_APP_WILLENTERBACKGROUND:
            m2_surface_gone();
            Log("app: background, presents held");
            break;
        case SDL_APP_DIDENTERFOREGROUND:
            m2_surface_ready();
            Log("app: foreground");
            break;
        case SDL_APP_LOWMEMORY:
            Log("app: low memory warning (guest arena %s)", ArenaUsage().c_str());
            break;
        default:
            break;
    }
    return 1;
}

#if TARGET_OS_IPHONE
bool AppleAppInactive() {
    std::lock_guard<std::mutex> lock(g_present_mutex);
    return g_surface_gone;
}
// One short turn of the main run loop, so UIKit can deliver the scene and app events (sceneDidBecomeActive ->
// m2_surface_ready) while the game's main thread waits.
void ApplePumpMainRunLoop() {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
}
#endif

// After the SDL window exists: lifecycle events, and the touch overlay on top of SDL's view (Swift).
void AppleWindowCreated(SDL_Window* window) {
    SDL_AddEventWatch(AppEvents, nullptr);
#if TARGET_OS_IPHONE
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if (SDL_GetWindowWMInfo(window, &info) && info.subsystem == SDL_SYSWM_UIKIT) {
        void* ui_window = static_cast<void*>(info.info.uikit.window);  // UIWindow*
        m2_ios_window_created(ui_window, nullptr);
    } else {
        Log("app: no UIKit window info (%s)", SDL_GetError());
    }
#else
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if (SettingInt("stats", 1) && SDL_GetWindowWMInfo(window, &info) && info.subsystem == SDL_SYSWM_COCOA)
        m2_macos_stats_overlay(static_cast<void*>(info.info.cocoa.window));
#endif
}

}  // namespace native
#endif  // __APPLE__
