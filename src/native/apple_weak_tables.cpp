// Mach-O cannot leave weak undefined references unresolved the way ELF does: runtime.cpp declares the function
// tables of the extra images (PhysX, cooking, APEX) weak, so on Apple an image that was not generated gets an empty
// table here. Only for missing images (Makefile: -DM2_WEAK_<image>): in the iOS archives a weak definition in
// libmafia2core.a would satisfy the reference before the linker ever pulls the real table from libmafia2game.a.
#ifdef __APPLE__
#include <cstdint>
extern "C" {
struct RecompTableEntry;
}
#define M2_WEAK_TABLE(suffix)                                                                     \
    extern "C" __attribute__((weak)) const uint64_t g_recomp_table_##suffix[2] = {0, 0};          \
    extern "C" __attribute__((weak)) const uint32_t g_recomp_count_##suffix = 0;
#ifdef M2_WEAK_physxcore
M2_WEAK_TABLE(physxcore)
#endif
#ifdef M2_WEAK_nxcooking
M2_WEAK_TABLE(nxcooking)
#endif
#ifdef M2_WEAK_apex_release
M2_WEAK_TABLE(apex_release)
#endif
#ifdef M2_WEAK_apex_clothing
M2_WEAK_TABLE(apex_clothing)
#endif
#ifdef M2_WEAK_apex_destructible
M2_WEAK_TABLE(apex_destructible)
#endif
#ifdef M2_WEAK_apex_emitter
M2_WEAK_TABLE(apex_emitter)
#endif
#ifdef M2_WEAK_apex_iofx
M2_WEAK_TABLE(apex_iofx)
#endif
#ifdef M2_WEAK_apex_particles
M2_WEAK_TABLE(apex_particles)
#endif
#endif
