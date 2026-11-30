# Apple port (macOS bring-up, iOS)

The same host as Android (`src/native`), built for Darwin arm64. D3D9 goes through DXVK (author's fork +
`patches/dxvk-apple.patch`) to MoltenVK and Metal. No game files are in the repository or the app: the game's code is
generated from your own GOG `pc/mafia2.exe`, the data is copied into the app's `Documents/game`.

1. `apple/build-deps.sh macos ios iossim`: SDL2, DXVK d3d9 (static), MoltenVK, build tools → `~/mafia2-re-data/<platform>`.
2. `GHIDRA_HOME=… apple/prepare-game.sh <game dir> <physx dir> ios`: function lists (Ghidra headless,
   `tools/ghidra/ExportFunctions.java`), generated C, `build/ios/libmafia2core.a` + `libmafia2game.a`.
   Without step 2 the app builds with a stub and says at start that the game code is missing.
3. Open `apple/ios/MafiaII.xcodeproj`, pick your team (automatic signing; the entitlements need a paid account), run.
4. Copy `pc/`, `edit/` and `physx/` into the app's `game` folder (Finder → iPhone → Files, or the Files app).

Tests (no game needed):
- `apple/tests/run_runtime_smoke.sh`: macOS, recompiled synthetic x86 image + D3D9 device on MoltenVK.
- `apple/tests/build_ios_smoke.sh iossim`: the same test as an iOS app (results in `Documents/runtime_smoke.txt`).

Guest memory: a fixed window at 512 GiB on macOS (64 GiB is reserved by macOS 27), anywhere the kernel has room on
iOS (`RECOMP_GUEST_BASE_DYNAMIC`, needs the extended virtual addressing entitlement).
