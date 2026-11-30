/* Stands in for the generated function table (build/recomp/all/table.c) when the game's code has not been generated
 * yet: the host links, and main.cpp says at start that the recompiled game code is missing. Never part of a real build:
 * the Makefile uses it only when build/recomp/all has no generated files. */
#include <stdint.h>
typedef void (*RecompFn)(void*);
const struct { uint32_t va; RecompFn fn; } g_recomp_table[1] = {{0, 0}};
const uint32_t g_recomp_count = 0;
