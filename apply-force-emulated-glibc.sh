#!/usr/bin/env bash
set -euo pipefail
root="$(cd "${1:?}" && pwd)"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
test -f "$guest"
python3 - "$guest" <<'PY'
from pathlib import Path
import sys, re
p = Path(sys.argv[1])
t = p.read_text()
if "WINLATOR_FORCE_EMULATED_GLIBC_V1" in t and t.count("BOX64_EMULATED_LIBS") >= 1 and t.count("WINLATOR_FORCE_EMULATED_GLIBC_V1") <= 3:
    if "FORCE_EMULATED_GLIBC_V1\n        // Marker" not in t:
        print("force emulated glibc already present")
        raise SystemExit(0)

t = re.sub(
    r'\n\s*// Marker: WINLATOR_FORCE_EMULATED_GLIBC_V1\n'
    r'(?:\s*//[^\n]*\n)*'
    r'\s*envVars\.put\("BOX64_EMULATED_LIBS"[^;]*;\n'
    r'(?:\s*if \(!envVars\.has\("LANG"\)\)[^\n]*\n)*'
    r'(?:\s*if \(!envVars\.has\("LC_ALL"\)\)[^\n]*\n)*'
    r'(?:\s*if \(!envVars\.has\("LC_CTYPE"\)\)[^\n]*\n)*',
    '\n',
    t,
)

block = '''envVars.put("BOX64_LD_LIBRARY_PATH", box64LibPath);
        // Marker: WINLATOR_FORCE_EMULATED_GLIBC_V1
        // Guest libc is baked at lib/x86_64-linux-gnu; force emulated (not Bionic wraps)
        envVars.put("BOX64_EMULATED_LIBS", "libc.so.6:libpthread.so.0:libdl.so.2:libm.so.6:librt.so.1:libresolv.so.2:ld-linux-x86-64.so.2");
        if (!envVars.has("LANG")) envVars.put("LANG", "C.UTF-8");
        if (!envVars.has("LC_ALL")) envVars.put("LC_ALL", "C.UTF-8");
        if (!envVars.has("LC_CTYPE")) envVars.put("LC_CTYPE", "C.UTF-8");'''

t2, n = re.subn(
    r'envVars\.put\("BOX64_LD_LIBRARY_PATH", box64LibPath\);',
    block,
    t,
)
if n < 1:
    raise SystemExit("no BOX64_LD_LIBRARY_PATH put found")
t = t2

if "BOX64_EMULATED_LIBS" not in t.split("String[] keys")[1][:500]:
    t = t.replace(
        '"HOME","PATH","LD_LIBRARY_PATH","BOX64_LD_LIBRARY_PATH","WINEDLLPATH","WINEPREFIX"',
        '"HOME","PATH","LD_LIBRARY_PATH","BOX64_LD_LIBRARY_PATH","BOX64_EMULATED_LIBS","LANG","LC_ALL","WINEDLLPATH","WINEPREFIX"',
        1,
    )

p.write_text(t)
assert "BOX64_EMULATED_LIBS" in p.read_text()
print("OK: BOX64_EMULATED_LIBS injected (%d sites)" % n)
PY
