#!/usr/bin/env bash
# V3: extract bundled guest-x86_64-glibc.tzst into rootfs when libc.so.6 is missing.
# Never gate RootFS.isValid on guest libc.
set -euo pipefail
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
rfs="$root/app/app/src/main/java/com/winlator/xenvironment/RootFS.java"
test -f "$guest"

python3 - "$guest" "$rfs" <<'PY'
from pathlib import Path
import sys, re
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
            t, count=1, flags=re.DOTALL,
        )
        rfs.write_text(t2)
        print("OK: RootFS.isValid restored")
    else:
        print("RootFS.isValid stock")

t = guest.read_text()
if "WINLATOR_GUEST_GLIBC_REPAIR_V3" in t:
    print("guest glibc V3 already present")
    raise SystemExit(0)

if "import com.winlator.core.TarCompressorUtils;" not in t:
    t = t.replace(
        "import com.winlator.core.ProcessHelper;",
        "import com.winlator.core.ProcessHelper;\nimport com.winlator.core.TarCompressorUtils;",
        1,
    )

soft = r'''
    /**
     * Marker: WINLATOR_GUEST_GLIBC_REPAIR_V3
     * Install bundled x86_64 glibc (assets/guest-x86_64-glibc.tzst) so Box64 can
     * load a real guest libc instead of incomplete Bionic wraps for Wine ntdll.
     * Never blocks RootFS.isValid / container create.
     */
    private boolean ensureGuestX64Glibc(RootFS rootFS) {
        File rootDir = rootFS.getRootDir();
        File multiarch = new File(rootDir, "lib/x86_64-linux-gnu");
        File libc = new File(multiarch, "libc.so.6");
        if (libc.isFile() && libc.length() > 100000) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=present HOW=" + libc.getAbsolutePath()
                    + " size=" + libc.length());
            return true;
        }
        android.util.Log.w(TAG, "WHEN=guest_glibc RESULT=MISSING WHY=no_x86_64_libc FIX=extract_bundled_guest-x86_64-glibc.tzst");
        try {
            Context context = environment.getContext();
            multiarch.mkdirs();
            new File(rootDir, "lib64").mkdirs();
            new File(rootDir, "usr/lib/x86_64-linux-gnu").mkdirs();
            boolean ok = TarCompressorUtils.extract(
                    TarCompressorUtils.Type.ZSTD, context, "guest-x86_64-glibc.tzst", rootDir);
            android.util.Log.w(TAG, "WHEN=guest_glibc phase=extract_bundle ok=" + ok
                    + " libc_now=" + (libc.isFile() ? libc.length() : 0));
            if (libc.isFile() && libc.length() > 100000) {
                android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=extracted_bundle size=" + libc.length());
                return true;
            }
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=extract_threw HOW=" + e.getMessage(), e);
        }
        android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=STILL_MISSING"
                + " WHY=bundle_missing_or_extract_failed"
                + " HOW=box64_may_use_bionic_wrappers"
                + " FIX=ensure_guest-x86_64-glibc.tzst_in_apk_assets");
        return false;
    }

'''

if "private boolean ensureGuestX64Glibc" in t:
    t = re.sub(
        r"\n    /\*\*[\s\S]*?Marker: WINLATOR_GUEST_GLIBC_REPAIR_V[123][\s\S]*?private boolean ensureGuestX64Glibc\(RootFS rootFS\) \{[\s\S]*?\n    \}\n"
        r"(?:\n    private File findFileNamed[\s\S]*?\n    \}\n)?",
        "\n" + soft,
        t, count=1,
    )
elif "ensureGuestX64Glibc" not in t:
    for anchor in (
        "    private void ensureWineNtdllSymlinks(String wineRoot) {",
        "    private void extractBox64File() {",
    ):
        if anchor in t:
            t = t.replace(anchor, soft + "\n" + anchor, 1)
            break

if "ensureGuestX64Glibc(rootFS)" not in t:
    old = """    private int execGuestProgram() {
        RootFS rootFS = environment.getRootFS();
        File rootDir = rootFS.getRootDir();

        EnvVars envVars = new EnvVars();
"""
    new = """    private int execGuestProgram() {
        RootFS rootFS = environment.getRootFS();
        File rootDir = rootFS.getRootDir();

        ensureGuestX64Glibc(rootFS);

        EnvVars envVars = new EnvVars();
"""
    if old in t:
        t = t.replace(old, new, 1)
else:
    t = re.sub(
        r"boolean glibcOk = ensureGuestX64Glibc\(rootFS\);\s*"
        r"if \(!glibcOk\) \{\s*Log\.e\([^;]+;\s*\}\s*",
        "ensureGuestX64Glibc(rootFS);\n\n        ",
        t, count=1,
    )

guest.write_text(t)
assert "WINLATOR_GUEST_GLIBC_REPAIR_V3" in guest.read_text()
print("OK: GuestProgramLauncher V3 (extract bundled x86_64 glibc)")
print("apply-guest-glibc-repair done")
PY
echo "apply-guest-glibc-repair done"
