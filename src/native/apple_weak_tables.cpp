// Mach-O cannot leave weak undefined references unresolved the way ELF does: runtime.cpp declares the function
// tables of the extra images (PhysX, cooking, APEX) weak, so on Apple they get weak empty definitions here, which the
// real tables of build/recomp/<image> replace when those images are linked.
#ifdef __APPLE__
#include <cstdint>
extern "C" {
struct RecompTableEntry;
}
#define M2_WEAK_TABLE(suffix)                                                                     \
    extern "C" __attribute__((weak)) const uint64_t g_recomp_table_##suffix[2] = {0, 0};          \
    extern "C" __attribute__((weak)) const uint32_t g_recomp_count_##suffix = 0;
M2_WEAK_TABLE(physxcore)
M2_WEAK_TABLE(nxcooking)
M2_WEAK_TABLE(apex_release)
M2_WEAK_TABLE(apex_clothing)
M2_WEAK_TABLE(apex_destructible)
M2_WEAK_TABLE(apex_emitter)
M2_WEAK_TABLE(apex_iofx)
M2_WEAK_TABLE(apex_particles)
#endif
