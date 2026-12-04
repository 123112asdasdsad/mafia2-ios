# Native host (no Wine): the recompiled engine plus the Win32 emulation layer.
#   make                         Linux x86-64 executable (build/native/mafia2-native)
#   make PLATFORM=android [ABI=arm64-v8a|x86_64]
#                                libmain.so for the APK (android/build-apk.sh), against the libraries from
#                                android/build-deps.sh
PLATFORM ?= linux
.DEFAULT_GOAL := all
# Generated at the exe's own base: third_party/x86recomp/tools/recomp.py --functions all --split 400 --out build/recomp/all
RECOMP_DIR ?= ../../build/recomp/all
RUNTIME := ../../third_party/x86recomp/runtime
DXVK ?= $(HOME)/mafia2-re-data/deps/dxvk
# Guest memory: a 4 GiB window at 64 GiB (guest.h kGuestBase), clear of the low 4 GiB that Android's Java heap and
# Qualcomm's GPU driver use.
# Apple: 64 GiB is taken on macOS 27 (a system reservation spans 0x10_0000_0000-0x70_0000_0000), 512 GiB is free;
# iOS lays out its address space itself, so the window goes wherever the kernel has room (GUEST_BASE=dynamic).
NANTRIP ?= 0
GUEST_BASE ?= $(if $(filter macos,$(PLATFORM)),0x8000000000,$(if $(filter ios iossim,$(PLATFORM)),dynamic,0x1000000000))
GUEST_BASE_FLAGS := $(if $(filter dynamic,$(GUEST_BASE)),-DRECOMP_GUEST_BASE_DYNAMIC,-DRECOMP_GUEST_BASE=$(GUEST_BASE)ull)
COMMON_FLAGS := $(if $(filter 1,$(NANTRIP)),-DRECOMP_NAN_TRIP) -DRECOMP_FLAT_MEMORY $(GUEST_BASE_FLAGS) -fsigned-char -I$(RUNTIME)
# Generated code: flat memory turns G() into plain pointers. -O1 on the desktop keeps rebuilds quick; Android gets
# -O2 (clang: barely slower to build).
RECOMP_OPT ?= -O1
RECOMP_CFLAGS = -std=c11 $(RECOMP_OPT) $(RECOMP_EXTRA) -g0 -fno-strict-aliasing -fwrapv -fno-delete-null-pointer-checks -w $(COMMON_FLAGS) \
                $(TARGET_FLAGS)
CXXFLAGS = -std=c++17 -O2 -g -Wall -Wextra -Wno-unused-parameter $(COMMON_FLAGS) $(TARGET_FLAGS) \
           -I$(DXVK)/include/native/directx -I$(DXVK)/include/native/windows -I$(DXVK)/include/native/wsi \
           $(DEP_INCLUDES)

ifeq ($(PLATFORM),android)
ABI ?= arm64-v8a
NDK ?= $(HOME)/Android/Sdk/ndk/28.2.13676358
DEPS ?= $(HOME)/mafia2-re-data/android-deps/$(ABI)
TRIPLE := $(if $(filter x86_64,$(ABI)),x86_64,aarch64)-linux-android26
TOOLCHAIN := $(NDK)/toolchains/llvm/prebuilt/linux-x86_64/bin
CXX := $(TOOLCHAIN)/$(TRIPLE)-clang++
CC := $(TOOLCHAIN)/$(TRIPLE)-clang
OUT ?= ../../build/android/$(ABI)
# arm64: ARMv8.2 + RCpc (Cortex-A55/A76/X1 and newer, i.e. phones from 2019 on): LDAPR for the TSO acquire loads,
# inline LSE atomics. ARM_ARCH=armv8-a builds for older cores (Cortex-A53/A73), with outline atomics.
ARM_ARCH ?= armv8.2-a+rcpc
TARGET_FLAGS := -fPIC $(if $(filter arm64-v8a,$(ABI)),-march=$(ARM_ARCH) -mtune=cortex-a76 \
                $(if $(filter armv8-a,$(ARM_ARCH)),-moutline-atomics))
RECOMP_OPT := -O2
# arm64 is weakly ordered: guest memory accesses get x86-like ordering (runtime.h RECOMP_TSO); tso=0 to measure.
TSO ?= 1
RECOMP_EXTRA := $(if $(filter 1,$(TSO)),-DRECOMP_TSO)
DEP_INCLUDES := -I$(DEPS)/include
LDFLAGS := -shared -Wl,-Bsymbolic -static-libstdc++ -Wl,--no-undefined -L$(DEPS)/lib -ldxvk_d3d9 -lSDL2 -llog -landroid
# Adreno: Turnip and libadrenotools from android/build-turnip.sh (arm64 only; built without them otherwise).
TURNIP ?= $(HOME)/mafia2-re-data/android-turnip
ifneq ($(and $(filter arm64-v8a,$(ABI)),$(wildcard $(TURNIP)/lib/libadrenotools.a)),)
DEP_INCLUDES += -I$(TURNIP)/include -DMAFIA2RE_ADRENOTOOLS
LDFLAGS += -L$(TURNIP)/lib -ladrenotools -llinkernsbypass -ldl \
           -Wl,--defsym=android_get_device_api_level=mafia2re_device_api_level
# The driver probe program (turnip_probe.cpp): API 29 like libadrenotools, plain ARMv8.0 so one build runs on all.
EXTRA := $(OUT)/libturnipprobe.so
endif
BINARY := libmain.so
# Bink videos: static FFmpeg with only the Bink demuxer and decoders (~/mafia2-re-data/android-ffmpeg, see README).
FFMPEG_ANDROID ?= $(HOME)/mafia2-re-data/android-ffmpeg
ifneq ($(wildcard $(FFMPEG_ANDROID)/lib/libavcodec.a),)
LDFLAGS += -L$(FFMPEG_ANDROID)/lib -lavformat -lavcodec -lavutil -lm
BINK_FLAGS := -DMAFIA2RE_FFMPEG -I$(FFMPEG_ANDROID)/include
endif
else ifneq ($(filter macos ios iossim,$(PLATFORM)),)
# Apple (arm64): macOS for bring-up, iOS for the device (iossim: the simulator). Darwin shims are force-included
# (darwin_compat.h). DXVK's d3d9 links statically (apple/build-deps.sh builds it, with SDL2 and MoltenVK).
APPLE_DEPS ?= $(HOME)/mafia2-re-data/$(PLATFORM)
SDK_NAME := $(if $(filter macos,$(PLATFORM)),macosx,$(if $(filter iossim,$(PLATFORM)),iphonesimulator,iphoneos))
SDKROOT := $(shell xcrun --sdk $(SDK_NAME) --show-sdk-path)
CXX := $(shell xcrun --sdk $(SDK_NAME) -f clang++)
CC := $(shell xcrun --sdk $(SDK_NAME) -f clang)
AR := $(shell xcrun --sdk $(SDK_NAME) -f ar)
OUT ?= ../../build/$(PLATFORM)
MIN_OS := $(if $(filter macos,$(PLATFORM)),-mmacosx-version-min=13.0,$(if $(filter iossim,$(PLATFORM)),-mios-simulator-version-min=17.0,-miphoneos-version-min=17.0))
# Apple A14/M1 and newer: ARMv8.4 with RCpc (LDAPR for the TSO acquire loads) and LSE atomics.
TARGET_FLAGS := -arch arm64 -isysroot $(SDKROOT) $(MIN_OS) -mcpu=apple-m1 -include darwin_compat.h
RECOMP_OPT := -O2
# The x86 ordering of guest memory accesses (LDAPR/STLR for every load and store) is what the recompiled renderer
# pays most for: macOS bench, first mission, TSO=0: render thread 4.1 ms of CPU a frame instead of 5.6-6.6, all
# threads 11.3 ms instead of 17.6-22.4. The iPhone build (two performance cores, the frame is CPU-bound) is built
# without it; make TSO=1 brings it back if lock-free code of the game misbehaves. Delete $(OUT)/gen and genx after
# changing it: the flag is not a dependency.
TSO ?= $(if $(filter ios,$(PLATFORM)),0,1)
RECOMP_EXTRA := $(if $(filter 1,$(TSO)),-DRECOMP_TSO)
DEP_INCLUDES := -I$(APPLE_DEPS)/include
DXVK_BUILD ?= $(APPLE_DEPS)/dxvk
DXVK_LIBS := $(DXVK_BUILD)/src/d3d9/libdxvk_d3d9_static.a $(DXVK_BUILD)/src/dxso/libdxso.a $(DXVK_BUILD)/src/dxvk/libdxvk.a \
             $(DXVK_BUILD)/src/spirv/libspirv.a $(DXVK_BUILD)/src/vulkan/libvkcommon.a $(DXVK_BUILD)/src/wsi/libwsi.a \
             $(DXVK_BUILD)/src/util/libutil.a $(DXVK_BUILD)/subprojects/libdisplay-info/libdisplay-info.a
APPLE_FRAMEWORKS := -framework Foundation -framework Metal -framework QuartzCore -framework IOSurface -framework CoreAudio \
                    -framework AudioToolbox -framework AVFoundation -framework GameController -framework CoreHaptics \
                    -framework CoreFoundation -framework CoreGraphics -framework CoreMotion -framework IOKit \
                    $(if $(filter macos,$(PLATFORM)),-framework Cocoa -framework Carbon -framework ForceFeedback,-framework UIKit) \
                    -liconv -lc++
FFMPEG_APPLE ?= $(APPLE_DEPS)/ffmpeg
ifneq ($(wildcard $(FFMPEG_APPLE)/lib/libavcodec.a),)
FFMPEG_LIBS := -L$(FFMPEG_APPLE)/lib -lavformat -lavcodec -lavutil
BINK_FLAGS := -DMAFIA2RE_FFMPEG -I$(FFMPEG_APPLE)/include
endif
# macOS: an executable (MoltenVK found by SDL at run time, or linked: MOLTENVK_LIB). iOS: libmafia2core.a for the Xcode
# app (apple/ios), which links SDL2, MoltenVK and this archive.
ifeq ($(PLATFORM),macos)
BINARY := mafia2-native
MOLTENVK_LIB ?=
LDFLAGS := -arch arm64 -isysroot $(SDKROOT) $(MIN_OS) $(DXVK_LIBS) $(APPLE_DEPS)/lib/libSDL2.a $(MOLTENVK_LIB) $(FFMPEG_LIBS) \
           $(APPLE_FRAMEWORKS) -Wl,-export_dynamic
else
BINARY := libmafia2core.a
LINK_AS_ARCHIVE := 1
endif
else
CXX ?= g++
CC ?= gcc
OUT ?= ../../build/native
# DXVK native (D3D9 on Vulkan) for the desktop build.
DXVK_LIB ?= $(DXVK)/build-native/src/d3d9
FFMPEG_CFLAGS := $(shell pkg-config --cflags libavformat libavcodec libavutil 2>/dev/null)
FFMPEG_LIBS := $(shell pkg-config --libs libavformat libavcodec libavutil 2>/dev/null)
TARGET_FLAGS := $(if $(FFMPEG_LIBS),-DMAFIA2RE_FFMPEG $(FFMPEG_CFLAGS))
DEP_INCLUDES :=
LDFLAGS := $(FFMPEG_LIBS) -pthread -L$(DXVK_LIB) -Wl,-rpath,$(DXVK_LIB) -ldxvk_d3d9 -lSDL2
BINARY := mafia2-native
endif

SRCS := main.cpp memory.cpp loader.cpp imports.cpp runtime.cpp thread.cpp kernel32.cpp msvcrt.cpp user32.cpp \
        advapi32.cpp misc.cpp d3d9.cpp input.cpp dinput.cpp gamepad.cpp config.cpp watchdog.cpp vulkan_driver.cpp \
        perf_hint.cpp stubs.cpp dsound.cpp profiler.cpp bf2_imports.cpp m2_imports.cpp m2_script.cpp m2_feel.cpp m2_mod_cut.cpp bink.cpp menu_video.cpp debug.cpp autoplay.cpp
ifneq ($(filter macos ios iossim,$(PLATFORM)),)
SRCS += apple_weak_tables.cpp apple_bridge.cpp
endif
# Images without generated code get empty tables (apple_weak_tables.cpp); the object is rebuilt every run (cheap).
MISSING_IMAGES = $(foreach i,$(EXTRA_IMAGES),$(if $(wildcard ../../build/recomp/$(i)/*.c),,$(i)))
$(OUT)/apple_weak_tables.o: CXXFLAGS += $(foreach i,$(MISSING_IMAGES),-DM2_WEAK_$(i))
$(OUT)/apple_weak_tables.o: FORCE
FORCE:
.PHONY: FORCE
EXTRA_IMAGES := physxcore nxcooking apex_release apex_clothing apex_destructible apex_emitter apex_iofx apex_particles
GEN := $(wildcard $(RECOMP_DIR)/*.c)
GENX := $(foreach i,$(EXTRA_IMAGES),$(wildcard ../../build/recomp/$(i)/*.c))
GAME_OBJS = $(GEN:$(RECOMP_DIR)/%.c=$(OUT)/gen/%.o) $(patsubst ../../build/recomp/%.c,$(OUT)/genx/%.o,$(GENX))
# Apple: without generated code (no game here yet) a stub table keeps the build linkable; the binary then reports it.
ifneq ($(filter macos ios iossim,$(PLATFORM)),)
ifeq ($(strip $(GEN)),)
GAME_OBJS += $(OUT)/recomp_stub_table.o
endif
endif
ifeq ($(LINK_AS_ARCHIVE),1)
OBJS = $(SRCS:%.cpp=$(OUT)/%.o)
EXTRA += $(OUT)/libmafia2game.a
else
OBJS = $(SRCS:%.cpp=$(OUT)/%.o) $(GAME_OBJS)
endif

ifeq ($(PLATFORM),macos)
OBJS += $(OUT)/apple_overlay.o
endif

all: $(OUT)/$(BINARY) $(EXTRA)

$(OUT)/libturnipprobe.so: turnip_probe.cpp turnip_load.h
	@mkdir -p $(dir $@)
	$(TOOLCHAIN)/aarch64-linux-android29-clang++ -std=c++17 -O2 -fPIE -pie -march=armv8-a -moutline-atomics -static-libstdc++ \
		-I$(TURNIP)/include -o $@ $< -L$(TURNIP)/lib -ladrenotools -llinkernsbypass -ldl -llog

ifeq ($(LINK_AS_ARCHIVE),1)
# iOS: the host (libmafia2core.a) and the recompiled game, PhysX and APEX (libmafia2game.a) for the Xcode app.
$(OUT)/$(BINARY): $(OBJS)
	rm -f $@
	$(AR) rcs $@ $^
$(OUT)/libmafia2game.a: $(GAME_OBJS)
	rm -f $@
	$(AR) rcs $@ $^
else
$(OUT)/$(BINARY): $(OBJS)
	$(CXX) -o $@ $^ $(LDFLAGS)
endif

$(OUT)/bink.o: CXXFLAGS += $(BINK_FLAGS)
$(OUT)/menu_video.o: CXXFLAGS += $(BINK_FLAGS)

$(OUT)/%.o: %.cpp guest.h win.h turnip_load.h darwin_compat.h $(RUNTIME)/runtime.h d3d9_gen.inc
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) -c -o $@ $<

$(OUT)/apple_overlay.o: apple_overlay.mm
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) -fobjc-arc -c -o $@ $<

$(OUT)/recomp_stub_table.o: recomp_stub_table.c
	@mkdir -p $(dir $@)
	$(CC) $(RECOMP_CFLAGS) -c -o $@ $<

$(OUT)/gen/%.o: $(RECOMP_DIR)/%.c $(RUNTIME)/runtime.h $(RUNTIME)/runtime_fp.h $(RUNTIME)/runtime_simd.h
	@mkdir -p $(dir $@)
	$(CC) $(RECOMP_CFLAGS) -c -o $@ $<

$(OUT)/genx/%.o: ../../build/recomp/%.c $(RUNTIME)/runtime.h $(RUNTIME)/runtime_fp.h $(RUNTIME)/runtime_simd.h
	@mkdir -p $(dir $@)
	$(CC) $(RECOMP_CFLAGS) -c -o $@ $<

clean:
	rm -rf $(OUT)

.PHONY: all clean
