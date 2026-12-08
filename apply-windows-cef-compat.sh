#!/usr/bin/env bash
# Expand real Windows/CEF compatibility using existing packages and Box64 profiles.
# Not stubs, not empty DLLs, not diagnostic-only UI.
set -euo pipefail
root="${1:?usage: $0 <winlator-root>}"
java="$root/app/app/src/main/java/com/winlator"
assets="$root/app/app/src/main/assets"
container="$java/container/Container.java"
box64rc="$assets/box64/default.box64rc"
launcher="$java/xenvironment/components/GuestProgramLauncherComponent.java"

# 1) Enable native DirectShow package by default (quartz/amstream from wincomponents assets)
if [ -f "$container" ]; then
  python3 - <<PY
from pathlib import Path
p = Path(r"""$container""")
t = p.read_text()
old = 'public static final String DEFAULT_WINCOMPONENTS = "direct3d=1,directsound=1,directmusic=1,directshow=0,directplay=0,xaudio=1,vcrun2005=0,vcrun2010=1,wmdecoder=1";'
new = 'public static final String DEFAULT_WINCOMPONENTS = "direct3d=1,directsound=1,directmusic=1,directshow=1,directplay=0,xaudio=1,vcrun2005=0,vcrun2010=1,wmdecoder=1";'
if old in t:
    p.write_text(t.replace(old, new, 1))
    print("DEFAULT_WINCOMPONENTS: directshow=1")
elif "directshow=1" in t and "DEFAULT_WINCOMPONENTS" in t:
    print("DEFAULT_WINCOMPONENTS already has directshow=1")
else:
    import re
    t2, n = re.subn(r"directshow=0", "directshow=1", t, count=1)
    if n:
        p.write_text(t2)
        print("DEFAULT_WINCOMPONENTS: directshow=0 -> 1")
    else:
        print("WARN: could not patch DEFAULT_WINCOMPONENTS")
PY
fi

# 2) CEF / Chromium / Electron Box64 dynarec + Wine args profiles
if [ -f "$box64rc" ]; then
  if grep -q '\[libcef\.dll\]' "$box64rc"; then
    echo "box64rc already has libcef profiles"
  else
    cat >> "$box64rc" << 'EOF'

# --- Winlator-Plus: CEF / Chromium / Electron compatibility ---
[libcef.dll]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_DYNAREC_CALLRET=0
BOX64_DYNAREC_FASTNAN=0
BOX64_DYNAREC_FASTROUND=0

[chrome.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_ENV=WINEARGS=--disable-gpu-sandbox --disable-seccomp-filter-sandbox --no-sandbox --disable-features=RendererCodeIntegrity

[chrome_proxy.exe]
BOX64_DYNAREC_STRONGMEM=1

[msedge.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_ENV=WINEARGS=--disable-gpu-sandbox --no-sandbox

[msedgewebview2.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2

[electron.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_ENV=WINEARGS=--disable-gpu-sandbox --no-sandbox --disable-seccomp-filter-sandbox

[*electron*]
BOX64_DYNAREC_STRONGMEM=1

[RobloxPlayerBeta.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2

[RobloxPlayerLauncher.exe]
BOX64_DYNAREC_STRONGMEM=1

[Discord.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_ENV=WINEARGS=--disable-gpu-sandbox --no-sandbox

[spotify.exe]
BOX64_DYNAREC_STRONGMEM=1

[UnityCrashHandler64.exe]
BOX64_EXIT=1

[UnityCrashHandler32.exe]
BOX64_EXIT=1

[crashpad_handler.exe]
BOX64_EXIT=1
EOF
    echo "Appended CEF/Chromium Box64 profiles"
  fi
fi

# 3) Launcher: real Wine esync/fsync defaults (threading for CEF multiprocess)
if [ -f "$launcher" ]; then
  python3 - <<PY
from pathlib import Path
p = Path(r"""$launcher""")
t = p.read_text()
if "CEF_COMPAT_ENV" in t:
    print("Launcher CEF env already present")
else:
    anchor = 'envVars.put("BOX64_DYNACACHE_MIN", "30");'
    if anchor in t:
        block = '''envVars.put("BOX64_DYNACACHE_MIN", "30");
        // CEF_COMPAT_ENV: real Wine runtime knobs for browser/CEF titles
        if (!envVars.has("WINEESYNC")) envVars.put("WINEESYNC", "1");
        if (!envVars.has("WINEFSYNC")) envVars.put("WINEFSYNC", "1");'''
        p.write_text(t.replace(anchor, block, 1))
        print("Launcher: WINEESYNC/WINEFSYNC defaults")
    else:
        print("WARN: launcher dynacache anchor not found")
PY
fi

echo "apply-windows-cef-compat: done"
