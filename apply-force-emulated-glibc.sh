#!/usr/bin/env bash
# Soft fallback: only force emulated guest glibc for wineserver (needs __ctype_*_loc).
# Default path stays native(wrapped) Bionic for wine/explorer/games.
set -euo pipefail
root="$(cd "${1:?}" && pwd)"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
rc="$root/app/app/src/main/assets/box64/default.box64rc"
test -f "$guest"

python3 - "$guest" "$rc" <<'PY'
from pathlib import Path
import sys, re
guest = Path(sys.argv[1])
rc = Path(sys.argv[2]) if len(sys.argv) > 2 else None

t = guest.read_text()

# Remove any previous GLOBAL BOX64_EMULATED_LIBS force blocks
t2 = re.sub(
    r'\n\s*// Marker: WINLATOR_FORCE_EMULATED_GLIBC_V1\n'
    r'(?:\s*//[^\n]*\n)*'
    r'\s*envVars\.put\("BOX64_EMULATED_LIBS"[^;]*;\n'
    r'(?:\s*if \(!envVars\.has\("LANG"\)\)[^\n]*\n)*'
    r'(?:\s*if \(!envVars\.has\("LC_ALL"\)\)[^\n]*\n)*'
    r'(?:\s*if \(!envVars\.has\("LC_CTYPE"\)\)[^\n]*\n)*',
    '\n',
    t,
)
if t2 != t:
    print("Removed global BOX64_EMULATED_LIBS force")
    t = t2

# Mild locale fix only (charset 'Saturday') — not a glibc force
if "WINLATOR_LOCALE_C_UTF8_V1" not in t:
    needle = 'envVars.put("BOX64_LD_LIBRARY_PATH", box64LibPath);'
    block = '''envVars.put("BOX64_LD_LIBRARY_PATH", box64LibPath);
        // Marker: WINLATOR_LOCALE_C_UTF8_V1
        if (!envVars.has("LANG")) envVars.put("LANG", "C.UTF-8");
        if (!envVars.has("LC_ALL")) envVars.put("LC_ALL", "C.UTF-8");
        if (!envVars.has("LC_CTYPE")) envVars.put("LC_CTYPE", "C.UTF-8");'''
    t, n = re.subn(re.escape(needle), block, t)
    print(f"Locale C.UTF-8 inject sites={n}")

t = t.replace(
    '"HOME","PATH","LD_LIBRARY_PATH","BOX64_LD_LIBRARY_PATH","BOX64_EMULATED_LIBS","LANG","LC_ALL","WINEDLLPATH","WINEPREFIX"',
    '"HOME","PATH","LD_LIBRARY_PATH","BOX64_LD_LIBRARY_PATH","LANG","LC_ALL","WINEDLLPATH","WINEPREFIX"',
)

guest.write_text(t)
print("GuestProgramLauncher: no global EMULATED_LIBS")

if rc and rc.is_file():
    r = rc.read_text()
    if "WINLATOR_WINESERVER_EMULATED_GLIBC_V1" in r:
        print("box64rc wineserver profile already present")
    else:
        profile = """
# Marker: WINLATOR_WINESERVER_EMULATED_GLIBC_V1
# Only wineserver needs full guest glibc (__ctype_*_loc missing in Bionic wraps).
# wine/explorer/games stay on native(wrapped) for speed.
[wineserver]
BOX64_EMULATED_LIBS=libc.so.6:libpthread.so.0:libdl.so.2:libm.so.6:librt.so.1:libresolv.so.2

"""
        rc.write_text(profile + r)
        print("OK: box64rc [wineserver] EMULATED_LIBS only")
else:
    print("WARN: default.box64rc not found")
PY
