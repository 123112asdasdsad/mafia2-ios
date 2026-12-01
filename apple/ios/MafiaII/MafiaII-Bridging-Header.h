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
