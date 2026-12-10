#!/usr/bin/env bash
# Repair missing guest x86_64 glibc (libc.so.6) so Box64 can relocate Wine ntdll.so.
# Root cause of: wine: could not load ntdll.so + Symbol __errno_location / shm_open not found
set -euo pipefail
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
rfs="$root/app/app/src/main/java/com/winlator/xenvironment/RootFS.java"
test -f "$guest"

python3 - "$guest" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
t = p.read_text()
if "WINLATOR_GUEST_GLIBC_REPAIR_V1" in t:
    print("guest glibc repair already present")
    raise SystemExit(0)

if "import com.winlator.core.TarCompressorUtils;" not in t:
    t = t.replace(
        "import com.winlator.core.ProcessHelper;",
        "import com.winlator.core.ProcessHelper;\nimport com.winlator.core.TarCompressorUtils;",
        1,
    )

method = r'''
    /**
     * Marker: WINLATOR_GUEST_GLIBC_REPAIR_V1
     * Wine x86_64-unix ntdll.so must link against a real guest glibc.
     * If libc.so.6 is missing, Box64 falls back to native-wrapped libc and
     * fails relocation (__errno_location, shm_open, __xpg_basename).
     */
    private boolean ensureGuestX64Glibc(RootFS rootFS) {
        final String TAG_HW = "WinlatorHW";
        File rootDir = rootFS.getRootDir();
        File multiarch = new File(rootDir, "lib/x86_64-linux-gnu");
        File usrMulti = new File(rootDir, "usr/lib/x86_64-linux-gnu");
        File libc = new File(multiarch, "libc.so.6");
        File libcUsr = new File(usrMulti, "libc.so.6");

        android.util.Log.i(TAG, "WHEN=guest_glibc phase=probe multiarch=" + multiarch.getAbsolutePath()
                + " libc_exists=" + libc.isFile()
                + " libc_usr_exists=" + libcUsr.isFile()
                + " multiarch_dir=" + multiarch.isDirectory());

        if (libc.isFile() && libc.length() > 1024) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=libc.so.6_present HOW=" + libc.getAbsolutePath() + " size=" + libc.length());
            return true;
        }
        if (libcUsr.isFile() && libcUsr.length() > 1024) {
            try {
                multiarch.mkdirs();
                if (!libc.exists()) {
                    Os.symlink(libcUsr.getAbsolutePath(), libc.getAbsolutePath());
                }
            } catch (Throwable e) {
                try {
                    multiarch.mkdirs();
                    FileUtils.copy(libcUsr, libc);
                } catch (Throwable e2) {
                    android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=cannot_link_usr_libc HOW=" + e2.getMessage());
                }
            }
            if (libc.isFile()) {
                android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=linked_from_usr_lib HOW=" + libc.getAbsolutePath());
                return true;
            }
        }

        if (multiarch.isDirectory()) {
            File[] files = multiarch.listFiles();
            if (files != null) {
                File ver = null;
                for (File f : files) {
                    String n = f.getName();
                    if (f.isFile() && n.startsWith("libc-") && n.endsWith(".so") && f.length() > 1024) {
                        ver = f;
                        break;
                    }
                }
                if (ver != null) {
                    try {
                        if (libc.exists()) libc.delete();
                        Os.symlink(ver.getName(), libc.getAbsolutePath());
                        android.util.Log.w(TAG, "WHEN=guest_glibc RESULT=REPAIRED WHY=relinked_libc.so.6 HOW=symlink->" + ver.getName());
                    } catch (Throwable e) {
                        try {
                            FileUtils.copy(ver, libc);
                            android.util.Log.w(TAG, "WHEN=guest_glibc RESULT=REPAIRED WHY=copied_versioned_libc HOW=" + ver.getName());
                        } catch (Throwable e2) {
                            android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=relink_failed HOW=" + e2.getMessage());
                        }
                    }
                    if (libc.isFile() && libc.length() > 1024) return true;
                }
            }
        }

        android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=MISSING"
                + " WHY=libc.so.6_not_in_rootfs"
                + " HOW=Box64_will_use_native_wrapped_libc_and_ntdll_relocation_will_fail"
                + " FIX=re-extracting_rootfs.tzst_from_assets");
        android.util.Log.e(TAG_HW, "WHEN=guest_glibc RESULT=FAIL WHY=missing_guest_libc FIX=extracting_rootfs.tzst");
        try {
            Context context = environment.getContext();
            multiarch.mkdirs();
            boolean ok = TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, context, "rootfs.tzst", rootDir);
            android.util.Log.w(TAG, "WHEN=guest_glibc phase=reextract_rootfs ok=" + ok);
            try {
                TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, context, "rootfs_patches.tzst", rootDir);
            } catch (Throwable ignored) {}
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=reextract_threw HOW=" + e.getMessage(), e);
        }

        if (libc.isFile() && libc.length() > 1024) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=reextract_restored_libc HOW=" + libc.getAbsolutePath() + " size=" + libc.length());
            return true;
        }

        try {
            File found = findFileNamed(rootDir, "libc.so.6", 0, 6);
            if (found != null && found.isFile() && found.length() > 1024) {
                multiarch.mkdirs();
                if (!libc.getAbsolutePath().equals(found.getAbsolutePath())) {
                    try {
                        Os.symlink(found.getAbsolutePath(), libc.getAbsolutePath());
                    } catch (Throwable e) {
                        FileUtils.copy(found, libc);
                    }
                }
                if (libc.isFile()) {
                    android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=found_elsewhere HOW=" + found.getAbsolutePath());
                    return true;
                }
            }
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=guest_glibc search_failed HOW=" + e.getMessage());
        }

        android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FATAL"
                + " WHY=guest_x86_64_libc_unavailable_after_repair"
                + " HOW=Wine_ntdll.so_cannot_relocate"
                + " FIX=Settings_reinstall_ImageFS_or_reinstall_APK");
        android.util.Log.e(TAG_HW, "WHEN=verdict RESULT=NO_GUEST_LIBC WHY=ntdll_will_fail ACTION=reinstall_ImageFS");
        return false;
    }

    private File findFileNamed(File dir, String name, int depth, int maxDepth) {
        if (dir == null || !dir.isDirectory() || depth > maxDepth) return null;
        File[] kids = dir.listFiles();
        if (kids == null) return null;
        for (File k : kids) {
            if (k.isFile() && name.equals(k.getName()) && k.length() > 1024) return k;
        }
        for (File k : kids) {
            if (k.isDirectory()) {
                String n = k.getName();
                if (n.equals("proc") || n.equals("sys") || n.equals("dev") || n.equals(".wine")) continue;
                File hit = findFileNamed(k, name, depth + 1, maxDepth);
                if (hit != null) return hit;
            }
        }
        return null;
    }

'''

anchor = "    private void ensureWineNtdllSymlinks(String wineRoot) {"
if anchor not in t:
    anchor = "    private void extractBox64File() {"
if anchor not in t:
    raise SystemExit("no insertion anchor")
t = t.replace(anchor, method + "\n" + anchor, 1)

old = """    private int execGuestProgram() {
        RootFS rootFS = environment.getRootFS();
        File rootDir = rootFS.getRootDir();

        EnvVars envVars = new EnvVars();
"""
new = """    private int execGuestProgram() {
        RootFS rootFS = environment.getRootFS();
        File rootDir = rootFS.getRootDir();

        boolean glibcOk = ensureGuestX64Glibc(rootFS);
        if (!glibcOk) {
            Log.e(TAG, "WHEN=execGuest RESULT=ABORT WHY=guest_glibc_missing HOW=refusing_to_start_wine_without_libc.so.6");
        }

        EnvVars envVars = new EnvVars();
"""
if old not in t:
    raise SystemExit("execGuestProgram header not found")
t = t.replace(old, new, 1)

if 'guest libc.so.6=' in t and 'guest librt' not in t:
    t = t.replace(
        'dump.append("guest libc.so.6=").append(libcGuest.getPath()).append(" exists=").append(libcGuest.isFile()).append(\'\\n\');',
        'dump.append("guest libc.so.6=").append(libcGuest.getPath()).append(" exists=").append(libcGuest.isFile())\n'
        '            .append(" size=").append(libcGuest.isFile() ? libcGuest.length() : 0).append(\'\\n\');\n'
        '        File librtGuest = new File(rootDir, "lib/x86_64-linux-gnu/librt.so.1");\n'
        '        dump.append("guest librt.so.1=").append(librtGuest.getPath()).append(" exists=").append(librtGuest.isFile()).append(\'\\n\');',
        1,
    )

p.write_text(t)
assert "WINLATOR_GUEST_GLIBC_REPAIR_V1" in p.read_text()
print("OK: GuestProgramLauncher glibc repair")
PY

if [ -f "$rfs" ]; then
python3 - "$rfs" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
t = p.read_text()
if "WINLATOR_GUEST_GLIBC_REPAIR_V1" in t:
    print("RootFS already patched"); raise SystemExit(0)
old = """    public boolean isValid() {
        return rootDir.isDirectory() && getRFSVersionFile().exists();
    }"""
new = """    public boolean isValid() {
        // Marker: WINLATOR_GUEST_GLIBC_REPAIR_V1 — rootfs without guest glibc cannot run Wine/Box64
        if (!rootDir.isDirectory() || !getRFSVersionFile().exists()) return false;
        File libc = new File(rootDir, "lib/x86_64-linux-gnu/libc.so.6");
        File libcUsr = new File(rootDir, "usr/lib/x86_64-linux-gnu/libc.so.6");
        return (libc.isFile() && libc.length() > 1024) || (libcUsr.isFile() && libcUsr.length() > 1024);
    }"""
if old not in t:
    print("RootFS isValid pattern not found — skip")
else:
    t = t.replace(old, new, 1)
    p.write_text(t)
    print("OK: RootFS.isValid requires guest libc")
PY
fi
echo "apply-guest-glibc-repair done"
