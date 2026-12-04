// C interface of the native host (src/native/apple_bridge.cpp) for the Swift shell.


float m2_fps(void);
int m2_stats_text(char* buf, int size);
// 1 a player exists, 2 in a vehicle, 4 a movie plays, 8 the player state is known, 16 a menu background plays
int m2_game_state(void);
void m2_surface_gone(void);
void m2_surface_ready(void);
// SDL scancode, as a keyboard would send it
void m2_key(int scancode, int down);
// window points; relative = camera deltas, otherwise the menu cursor position
void m2_mouse_move(float x, float y, int relative);
// 1 left, 2 middle, 3 right
void m2_mouse_button(int button, int down, float x, float y);
// Touch input that the game reads the way it reads a mouse (input.cpp):
// a mouse button (1 left, 2 middle, 3 right) at the game's cursor
void m2_touch_button(int button, int down);
// camera deltas in points, handed over whole at the next read
void m2_look(float dx, float dy);
// the menus' trackpad: the cursor moves as far over the frame as the finger, in window points
void m2_cursor_by(float dx, float dy);
// a menu click at a window point
void m2_tap(float x, float y);
// the cursor's place is no longer known (after the camera moved it)
void m2_cursor_unknown(void);
// the game's cursor to a window point (it travels there by deltas; a button pressed next waits for it)
void m2_touch_cursor(float x, float y);
// the mouse wheel: the game's next (+1) / previous (-1) weapon
void m2_wheel(int steps);
int m2_key_state(int scancode);
void m2_input_to_game(void);
void m2_release_all(void);
// rumble (m2_feel.cpp): the pad's two motors right now, 0..1 (low = heavy, high = light and buzzy)
void m2_rumble_motors(float* low, float* high);
// the strongest hit since the last call: 1 with its strength and sharpness 0..1, or 0
int m2_rumble_tap(float* strength, float* sharpness);
// everything queued dropped (paused, vibration off, a pad in use)
void m2_rumble_clear(void);
void m2_log(const char* line);
void* m2_menu_video_open(const char* path, int* w, int* h, double* fps);
int m2_menu_video_frame(void* video, unsigned char* bgra, int stride);
void m2_menu_video_close(void* video);
// a frame-rate cap while the phone is hot (0: none)
void m2_fps_cap(int fps);
