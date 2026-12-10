#!/usr/bin/env bash
# Guest glibc probe only — do NOT gate RootFS.isValid on x86_64 libc (Winlator rootfs never ships it).
# Box64 Android Bionic wrappers handle ntdll symbols; missing guest libc is expected.
set -euo pipefail
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
rfs="$root/app/app/src/main/java/com/winlator/xenvironment/RootFS.java"
test -f "$guest"

python3 - "$guest" "$rfs" <<'PY'
from pathlib import Path
import sys
import re
guest = Path(sys.argv[1])
rfs = Path(sys.argv[2]) if len(sys.argv) > 2 else None

if rfs and rfs.is_file():
    t = rfs.read_text()
    if "lib/x86_64-linux-gnu/libc.so.6" in t and "isValid" in t:
        t2 = re.sub(
            r"public boolean isValid\(\) \{[^}]*lib/x86_64-linux-gnu/libc\.so\.6[^}]*\}",
            "public boolean isValid() {\n"
            "        return rootDir.isDirectory() && getRFSVersionFile().exists();\n"
            "    }",
            t,
            count=1,
            flags=re.DOTALL,
        )
        rfs.write_text(t2)
        print("OK: RootFS.isValid restored (no libc gate)")
    else:
        print("RootFS.isValid already stock")

t = guest.read_text()
if "WINLATOR_GUEST_GLIBC_REPAIR_V2" in t and "EXPECTED_MISSING" in t:
    print("guest glibc v2 already present")
    raise SystemExit(0)

soft = r'''
    /**
     * Marker: WINLATOR_GUEST_GLIBC_REPAIR_V2
     * Winlator rootfs does NOT ship x86_64 libc.so.6 — Box64 uses Bionic-wrapped libc.
     * Only log status; never block ImageFS validity or re-extract rootfs.tzst here.
     */
    private boolean ensureGuestX64Glibc(RootFS rootFS) {
        File rootDir = rootFS.getRootDir();
        File libc = new File(rootDir, "lib/x86_64-linux-gnu/libc.so.6");
        File libcUsr = new File(rootDir, "usr/lib/x86_64-linux-gnu/libc.so.6");
        boolean ok = (libc.isFile() && libc.length() > 1024) || (libcUsr.isFile() && libcUsr.length() > 1024);
        if (ok) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=guest_libc_present HOW="
                    + (libc.isFile() ? libc.getAbsolutePath() : libcUsr.getAbsolutePath()));
        } else {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=EXPECTED_MISSING"
                    + " WHY=winlator_rootfs_has_no_x86_64_libc"
                    + " HOW=box64_bionic_wrappers_provide_errno_shm_basename"
                    + " FIX=none");
        }
        return true; // never block startup
    }

'''

if "private boolean ensureGuestX64Glibc" in t:
    t = re.sub(
        r"\n    /\*\*[\s\S]*?Marker: WINLATOR_GUEST_GLIBC_REPAIR_V[12][\s\S]*?private boolean ensureGuestX64Glibc\(RootFS rootFS\) \{[\s\S]*?\n    \}\n"
        r"(?:\n    private File findFileNamed[\s\S]*?\n    \}\n)?",
        "\n" + soft,
        t,
        count=1,
    )
elif "ensureGuestX64Glibc" not in t:
    anchor = "    private void ensureWineNtdllSymlinks(String wineRoot) {"
    if anchor in t:
        t = t.replace(anchor, soft + "\n" + anchor, 1)

t = t.replace(
    """        boolean glibcOk = ensureGuestX64Glibc(rootFS);
        if (!glibcOk) {
            Log.e(TAG, "WHEN=execGuest RESULT=ABORT WHY=guest_glibc_missing HOW=refusing_to_start_wine_without_libc.so.6");
        }

""",
    """        ensureGuestX64Glibc(rootFS);

""",
)

guest.write_text(t)
assert "WINLATOR_GUEST_GLIBC_REPAIR_V2" in guest.read_text()
print("OK: GuestProgramLauncher glibc probe softened (V2)")
print("apply-guest-glibc-repair done")
PY
echo "apply-guest-glibc-repair done"
