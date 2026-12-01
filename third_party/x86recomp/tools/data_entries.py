#!/usr/bin/env python3
"""Function entries Ghidra missed: code addresses referenced only from data (CRT initializer tables, vtables,
callbacks) or from instruction immediates (`push offset callback`). Writes re/extra_functions.txt, read by recomp.py.

A candidate is a 4-byte value anywhere in the image that points into .text, outside every known function body,
and looks like a function start (16-byte aligned, preceded by int3/ret/nop padding, or a `jmp rel32` thunk of the
incremental-linking table, whose target is added too). False positives only cost some dead recompiled code: nothing
calls them."""
import bisect
import os
import sys

import pefile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import recomp  # noqa: E402  (config loading: tools/recomp/game.py or RECOMP_CONFIG)


def main():
    recomp.load_config(recomp.default_config())
    pe = pefile.PE(recomp.IMAGE, fast_load=True)
    base = pe.OPTIONAL_HEADER.ImageBase
    text = pe.sections[0]
    code_secs = [x for x in pe.sections if x.Characteristics & 0x20000000] or [text]  # executable sections
    lo = base + code_secs[0].VirtualAddress
    hi = base + code_secs[-1].VirtualAddress + code_secs[-1].Misc_VirtualSize
    code = bytearray(hi - lo)  # .text .. .textnc as one range, gaps zero
    for x in code_secs:
        d = x.get_data()[:x.Misc_VirtualSize]
        o = base + x.VirtualAddress - lo
        code[o:o + len(d)] = d
    code = bytes(code)
    starts, ends = [], {}
    with open(recomp.FUNCTIONS_CSV) as f:
        next(f)
        for row in f:
            p = row.split(",")
            va = int(p[0], 16)
            starts.append(va)
            ends[va] = va + int(p[1])
    starts.sort()

    end_set = set(ends.values())
    starts_set = set(starts)  # right after a known function (e.g. a fallback stub after its jmp)

    def inside(v):
        i = bisect.bisect_right(starts, v) - 1
        return i >= 0 and v < ends[starts[i]]

    def jmp_target(v):
        off = v - lo
        if not 0 <= off < len(code) - 5 or code[off] != 0xE9:
            return None
        t = (v + 5 + int.from_bytes(code[off + 1:off + 5], "little", signed=True)) & 0xFFFFFFFF
        return t if lo <= t < hi else None

    def looks_like_start(v):
        off = v - lo
        if code[off] in (0xCC, 0x00):
            return False
        if jmp_target(v):  # incremental-linking thunk table: back-to-back `jmp rel32`
            return True
        return v % 16 == 0 or code[off - 1] in (0xCC, 0xC3, 0x90) or code[off - 3] == 0xC2 or v in end_set or code[off - 5] == 0xE9 or code[off - 2] == 0xEB

    # MSVC frame prologues: push ebp; mov ebp, esp (55 8B EC) and the hot-patchable mov edi, edi; push ebp (8B FF 55).
    def prologue(v):
        off = v - lo
        return code[off:off + 3] == b"\x55\x8b\xec" or code[off:off + 3] == b"\x8b\xff\x55"

    # Right after a jump table: MSVC puts a switch's table of case addresses at the end of the function, and the next
    # function follows it directly, neither aligned nor padded. Two code pointers just before the address.
    def after_table(v):
        off = v - lo
        if off < 8:
            return False
        a = int.from_bytes(code[off - 4:off], "little")
        b2 = int.from_bytes(code[off - 8:off - 4], "little")
        return lo <= a < hi and lo <= b2 < hi

    found = set()
    hidden = 0
    for s in pe.sections:
        data = s.get_data()
        step = 1 if s in code_secs else 4  # immediates in code are unaligned
        for o in range(0, len(data) - 3, step):
            v = int.from_bytes(data[o:o + 4], "little")
            # A function Ghidra missed or folded into the previous one (e.g. right after that one's jump table, neither
            # aligned nor after padding) is still referenced: from data (a vtable slot) or from code (`mov [table],
            # offset f` filling a table at run time). Taken when a frame prologue starts exactly there, or when a jump
            # table ends right before it.
            if lo <= v < hi and v not in ends and (prologue(v) or after_table(v)) and v not in found and v not in starts_set:
                found.add(v)
                hidden += 1
                continue
            if lo <= v < hi and v not in ends and not inside(v):
                if looks_like_start(v):
                    found.add(v)
                elif s not in code_secs and code[v - lo] not in (0xCC, 0x00):
                    # a run of code pointers in data (CRT initializer tables, vtables): every slot is an entry
                    prev = int.from_bytes(data[o - 4:o], "little") if o >= 4 else 0
                    nxt = int.from_bytes(data[o + 4:o + 8], "little")
                    if lo <= prev < hi or lo <= nxt < hi:
                        found.add(v)
    # Functions Ghidra merged into the body of the previous one: MSVC pads between functions with int3 and starts the
    # next one 16-byte aligned; int3 never occurs inside a function body.
    merged = 0
    for off in range(16, len(code) - 1, 16):
        if code[off] == 0xCC or code[off - 1] != 0xCC:
            continue
        v = lo + off
        if v not in ends and inside(v):
            found.add(v)
            merged += 1
    print(f"{merged} starts inside Ghidra function bodies (merged functions)")
    print(f"{hidden} referenced entries after a jump table or at a frame prologue")

    # Thunk targets: the real function, often never referenced by anything else.
    for v in list(found) + starts:
        t = jmp_target(v)
        if t and t not in ends and not inside(t):
            found.add(t)
    # Entries no scan finds, listed by the image's config (e.g. labels inside a function reached through a table of
    # code addresses that also holds data).
    found.update(getattr(recomp, "KNOWN_ENTRIES", ()))
    out = recomp.EXTRA_FUNCTIONS
    with open(out, "w") as f:
        f.write("# Function entries missing from functions.csv (tools/recomp/data_entries.py)\n")
        for v in sorted(found):
            f.write(f"{v:08x}\n")
    print(f"{len(found)} extra entries -> {out}")


if __name__ == "__main__":
    sys.exit(main())
