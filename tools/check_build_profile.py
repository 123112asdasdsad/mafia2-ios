#!/usr/bin/env python3
"""Checks how well a build of mafia2.exe matches what the port was written against (the GOG build): every guest
address the host hard-codes (src/native) and the recompiler configs name (tools/recomp/game.py) is looked up in the
given exe - which section it falls in, whether a function starts there (Ghidra list + data entries of THIS exe), and
the first instruction. Static analysis of the file only: nothing is executed or modified.

    tools/check_build_profile.py <mafia2.exe> [re/decomp/functions.csv] [re/decomp/extra_functions.txt]
"""
import os
import re
import sys

import capstone
import pefile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HEX = re.compile(r"0x0?([0-9a-fA-F]{6,7})u?\b")


def sources():
    files = [os.path.join(ROOT, "tools", "recomp", "game.py")]
    nat = os.path.join(ROOT, "src", "native")
    files += sorted(os.path.join(nat, f) for f in os.listdir(nat) if f.endswith((".cpp", ".h")))
    return files


def main():
    exe = sys.argv[1]
    csv = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "re", "decomp", "functions.csv")
    extra = sys.argv[3] if len(sys.argv) > 3 else os.path.join(ROOT, "re", "decomp", "extra_functions.txt")
    pe = pefile.PE(exe)
    base = pe.OPTIONAL_HEADER.ImageBase
    img = pe.get_memory_mapped_image()
    end = base + pe.OPTIONAL_HEADER.SizeOfImage
    starts = set()
    if os.path.exists(csv):
        with open(csv) as f:
            next(f)
            starts |= {int(l.split(",", 1)[0], 16) for l in f if l.strip()}
    if os.path.exists(extra):
        with open(extra) as f:
            starts |= {int(l, 16) for l in (x.strip() for x in f) if l and not l.startswith("#")}
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32)

    def section(va):
        for s in pe.sections:
            lo = base + s.VirtualAddress
            if lo <= va < lo + max(s.Misc_VirtualSize, s.SizeOfRawData):
                return s.Name.rstrip(b"\0").decode(errors="replace"), bool(s.Characteristics & 0x20000000)
        return "headers" if va < base + 0x1000 else "?", False

    seen = {}
    for path in sources():
        rel = os.path.relpath(path, ROOT)
        for n, line in enumerate(open(path, errors="replace"), 1):
            if line.lstrip().startswith(("#include",)):
                continue
            for m in HEX.finditer(line):
                va = int(m.group(1), 16)
                if 0x401000 <= va < end:
                    seen.setdefault(va, []).append(f"{rel}:{n}")
    ok = mid = data = 0
    rows = []
    for va in sorted(seen):
        sec, code = section(va)
        where = ", ".join(seen[va][:2]) + (f" (+{len(seen[va]) - 2})" if len(seen[va]) > 2 else "")
        if code:
            ins = next(md.disasm(img[va - base:va - base + 16], va), None)
            text = f"{ins.mnemonic} {ins.op_str}" if ins else "(not decodable)"
            if va in starts:
                ok += 1
                verdict = "function start"
            else:
                mid += 1
                verdict = "inside code (not a listed function start)"
            rows.append(f"{va:08x}  {sec:8s} {verdict:42s} {text:34s} {where}")
        else:
            data += 1
            raw = img[va - base:va - base + 8].hex()
            rows.append(f"{va:08x}  {sec:8s} {'data':42s} {raw:34s} {where}")
    print("\n".join(rows))
    print(f"\n{len(seen)} addresses: {ok} function starts, {mid} other code addresses, {data} data addresses")


if __name__ == "__main__":
    main()
