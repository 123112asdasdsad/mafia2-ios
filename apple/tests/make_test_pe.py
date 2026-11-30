#!/usr/bin/env python3
"""Writes a tiny hand-assembled PE32 image (no game code) for the runtime bring-up test: a handful of x86 functions
that exercise the recompiler's paths the engine depends on - integer flags and loops, an indirect call through the
dispatcher, x87, SSE, a locked RMW, an import call (kernel32 thunk) and a fiber that switches back through
SwitchToFiber. Also writes the functions.csv the recompiler reads (Ghidra's export format) and a recompiler config.

Usage: make_test_pe.py <out dir>   ->  test.exe, functions.csv, recomp_test.py
"""
import os
import struct
import sys

BASE = 0x00400000
TEXT_RVA = 0x1000
IMP_RVA = 0x1200
IAT_RVA = 0x1260

# Each entry: (rva, bytes, description). Addresses are fixed so the C test can call them by VA.
FUNCS = []


def func(rva, code, what):
    FUNCS.append((rva, bytes(code), what))


iat = lambda i: struct.pack("<I", BASE + IAT_RVA + 4 * i)

# 0x401000 add(a, b): mov eax,[esp+4]; add eax,[esp+8]; ret
func(0x1000, [0x8B, 0x44, 0x24, 0x04, 0x03, 0x44, 0x24, 0x08, 0xC3], "add")
# 0x401010 sum(n) = n + ... + 1: mov ecx,[esp+4]; xor eax,eax; L: add eax,ecx; dec ecx; jnz L; ret
func(0x1010, [0x8B, 0x4C, 0x24, 0x04, 0x31, 0xC0, 0x01, 0xC8, 0x49, 0x75, 0xFB, 0xC3], "sum loop")
# 0x401020 call_ptr(fn) = fn(7, 5): mov eax,[esp+4]; push 5; push 7; call eax; add esp,8; ret
func(0x1020, [0x8B, 0x44, 0x24, 0x04, 0x6A, 0x05, 0x6A, 0x07, 0xFF, 0xD0, 0x83, 0xC4, 0x08, 0xC3], "indirect call")
# 0x401030 fmul(float a, float b) -> st0: fld dword [esp+4]; fmul dword [esp+8]; ret
func(0x1030, [0xD9, 0x44, 0x24, 0x04, 0xD8, 0x4C, 0x24, 0x08, 0xC3], "x87")
# 0x401040 sse(float a, float b) = (int)(a + b): movss xmm0,[esp+4]; addss xmm0,[esp+8]; cvttss2si eax,xmm0; ret
func(0x1040, [0xF3, 0x0F, 0x10, 0x44, 0x24, 0x04, 0xF3, 0x0F, 0x58, 0x44, 0x24, 0x08, 0xF3, 0x0F, 0x2C, 0xC0, 0xC3],
     "sse")
# 0x401060 xadd(int* p) = old *p, *p += 1: mov ecx,[esp+4]; mov eax,1; lock xadd [ecx],eax; ret
func(0x1060, [0x8B, 0x4C, 0x24, 0x04, 0xB8, 0x01, 0x00, 0x00, 0x00, 0xF0, 0x0F, 0xC1, 0x01, 0xC3], "lock xadd")
# 0x401070 tid() = GetCurrentThreadId(): call [iat0]; ret
func(0x1070, [0xFF, 0x15] + list(iat(0)) + [0xC3], "import call")
# 0x401080 fiber proc(main fiber): L: push dword [esp+4]; call [iat1 SwitchToFiber]; jmp L
func(0x1080, [0xFF, 0x74, 0x24, 0x04, 0xFF, 0x15] + list(iat(1)) + [0xEB, 0xF4], "fiber")
# 0x401090 rec(n): n nested guest calls, then the host probe (m2test.dll!ProbeSp) records the host stack pointer:
#   mov ecx,[esp+4]; test ecx,ecx; jz base; dec ecx; push ecx; call rec; add esp,4; ret; base: call [probe]; ret
IAT2_RVA = 0x1310
func(0x1090, [0x8B, 0x4C, 0x24, 0x04, 0x85, 0xC9, 0x74, 0x0B, 0x49, 0x51, 0xE8, 0xF1, 0xFF, 0xFF, 0xFF, 0x83, 0xC4, 0x04,
              0xC3, 0xFF, 0x15] + list(struct.pack("<I", BASE + IAT2_RVA)) + [0xC3], "recursion")


def build():
    text = bytearray(0x1000)
    for rva, code, _ in FUNCS:
        text[rva - TEXT_RVA:rva - TEXT_RVA + len(code)] = code
    # imports: one descriptor (kernel32.dll) and a null terminator; ILT at 0x1240, IAT at 0x1260
    names = [b"GetCurrentThreadId", b"SwitchToFiber"]
    hint_rvas = [0x12A0, 0x12C0]
    ilt_rva = 0x1240
    dll_rva = 0x1280
    o = IMP_RVA - TEXT_RVA
    text[o:o + 20] = struct.pack("<IIIII", ilt_rva, 0, 0, dll_rva, IAT_RVA)
    # second descriptor: m2test.dll!ProbeSp (a test-only import the harness implements); ILT 0x1300, IAT 0x1310
    text[o + 20:o + 40] = struct.pack("<IIIII", 0x1300, 0, 0, 0x1320, IAT2_RVA)
    struct.pack_into("<I", text, 0x1300 - TEXT_RVA, 0x1340)
    struct.pack_into("<I", text, IAT2_RVA - TEXT_RVA, 0x1340)
    text[0x1320 - TEXT_RVA:0x1320 - TEXT_RVA + 10] = b"m2test.dll"
    text[0x1340 - TEXT_RVA + 2:0x1340 - TEXT_RVA + 9] = b"ProbeSp"
    for i, h in enumerate(hint_rvas):
        struct.pack_into("<I", text, ilt_rva - TEXT_RVA + 4 * i, h)
        struct.pack_into("<I", text, IAT_RVA - TEXT_RVA + 4 * i, h)
        text[h - TEXT_RVA + 2:h - TEXT_RVA + 2 + len(names[i])] = names[i]
    text[dll_rva - TEXT_RVA:dll_rva - TEXT_RVA + 12] = b"kernel32.dll"

    hdr = bytearray(0x400)
    struct.pack_into("<HH", hdr, 0, 0x5A4D, 0)
    struct.pack_into("<I", hdr, 0x3C, 0x40)
    hdr[0x40:0x44] = b"PE\0\0"
    # COFF: i386, 1 section, optional header 0xE0, executable | 32-bit machine
    struct.pack_into("<HHIIIHH", hdr, 0x44, 0x14C, 1, 0, 0, 0, 0xE0, 0x0102)
    opt = 0x58
    struct.pack_into("<HBBIIIIII", hdr, opt, 0x10B, 9, 0, 0x1000, 0, 0, 0, TEXT_RVA, TEXT_RVA)
    struct.pack_into("<IIIIHHHHHHIIIIHHIIIIII", hdr, opt + 24, 0, BASE, 0x1000, 0x200, 5, 1, 0, 0, 5, 1, 0,
                     0x2000, 0x400, 0, 3, 0, 0x100000, 0x1000, 0x100000, 0x1000, 0, 16)
    # data directories: [1] imports
    struct.pack_into("<II", hdr, opt + 96 + 8, IMP_RVA, 60)
    sec = opt + 0xE0
    hdr[sec:sec + 8] = b".text\0\0\0"
    struct.pack_into("<IIIIIIHHI", hdr, sec + 8, 0x1000, TEXT_RVA, 0x1000, 0x400, 0, 0, 0, 0, 0xE0000020)
    return bytes(hdr) + bytes(text)


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    exe = os.path.join(out, "test.exe")
    with open(exe, "wb") as f:
        f.write(build())
    with open(os.path.join(out, "functions.csv"), "w") as f:
        f.write("address,size,thunk\n")
        for rva, code, _ in FUNCS:
            f.write("%08x,%d,false\n" % (BASE + rva, len(code)))
    with open(os.path.join(out, "recomp_test.py"), "w") as f:
        f.write("# Recompiler config for the bring-up test image (apple/tests/make_test_pe.py)\n")
        f.write("import os\nHERE = os.path.dirname(os.path.abspath(__file__))\n")
        f.write("IMAGE = os.path.join(HERE, 'test.exe')\n")
        f.write("FUNCTIONS_CSV = os.path.join(HERE, 'functions.csv')\n")
        f.write("EXTRA_FUNCTIONS = os.path.join(HERE, 'extra_functions.txt')\n")
        f.write("NATIVE_ALWAYS = True\n")
    print("wrote", exe)


if __name__ == "__main__":
    main()
