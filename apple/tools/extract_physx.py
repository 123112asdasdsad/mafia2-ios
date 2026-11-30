#!/usr/bin/env python3
"""Extracts the PhysX 2.8.3.37 runtime the port needs (PhysXCore_283.dll, NxCooking_283.dll) from the PhysX System
Software installer the game ships (3rd/ or Redist/PhysX_9.10.0513_SystemSoftware.msi). The MSI's cabinet is LZX
compressed: it is unpacked with the system's bsdtar. Usage: extract_physx.py <installer.msi> <out dir>"""
import os
import subprocess
import sys
import tempfile

import olefile
import pefile

# The 2.8.3.37 component: PhysXCore and NxCooking share its GUID suffix inside the installer.
COMPONENT = "B475FE6B_CFD7_3DAD_AD27_058EDC10A03C"


def main():
    msi, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        ole = olefile.OleFileIO(msi)
        cabs = []
        for st in ole.listdir():
            data = ole.openstream(st).read()
            if data[:4] == b"MSCF":
                path = os.path.join(tmp, f"{len(cabs)}.cab")
                open(path, "wb").write(data)
                cabs.append(path)
        x = os.path.join(tmp, "x")
        os.makedirs(x)
        for c in cabs:
            subprocess.run(["tar", "-xf", c, "-C", x], check=True)
        for name, dst in (("PhysXCore.dll", "PhysXCore_283.dll"), ("NxCooking.dll", "NxCooking_283.dll")):
            src = os.path.join(x, f"{name}.{COMPONENT}")
            if not os.path.exists(src):
                sys.exit(f"{name} 2.8.3.37 is not in {msi}")
            pe = pefile.PE(src, fast_load=True)
            if pe.FILE_HEADER.Machine != 0x14C:
                sys.exit(f"{name}: not a 32-bit x86 image")
            with open(src, "rb") as f, open(os.path.join(out, dst), "wb") as g:
                g.write(f.read())
            print(f"{dst}: {os.path.getsize(os.path.join(out, dst))} bytes")


if __name__ == "__main__":
    main()
