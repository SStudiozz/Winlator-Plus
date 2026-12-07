#!/usr/bin/env bash
set -euo pipefail

root="${1:?usage: $0 <winlator-root>}"
java_root="$root/app/app/src/main/java/com/winlator"
res_root="$root/app/app/src/main/res"
launcher="$java_root/xenvironment/components/GuestProgramLauncherComponent.java"
container="$java_root/container/Container.java"
detail="$java_root/ContainerDetailFragment.java"
layout="$res_root/layout/container_detail_fragment.xml"
strings="$res_root/values/strings.xml"
mkdir -p "$java_root/container"

cat > "$java_root/container/UPCManager.java" <<'JAVA'
package com.winlator.container;

import android.os.Build;
import android.os.StatFs;

import com.winlator.core.FileUtils;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** UPC policy and per-container cache identity/storage helpers. */
public final class UPCManager {
    public static final int DEFAULT_CACHE_LIMIT_MB = 512;
    public static final int MAX_CACHE_LIMIT_MB = 2560;
    public static final int MIN_CACHE_LIMIT_MB = 1;
    private static final String FINGERPRINT_KEY = "upcFingerprint";
    private static final String CACHE_LIMIT_KEY = "upcCacheLimitMB";
    private static final String RUNTIME_ID = "box64-0.4.5-1-upc-v1";

    private UPCManager() {}

    public static File getRoot(Container container) {
        return new File(container.getRootDir(), "upc");
    }

    public static File getBox64Dir(Container container) {
        return new File(getRoot(container), "box64");
    }

    public static File getBox64Dir(com.winlator.xenvironment.RootFS rootFS) {
        return new File(rootFS.getRootDir(), "home/" + com.winlator.xenvironment.RootFS.USER + "/upc/box64");
    }

    public static int getCacheLimitMB(Container container) {
        return parseCacheLimit(container.getExtra(CACHE_LIMIT_KEY, String.valueOf(DEFAULT_CACHE_LIMIT_MB)));
    }

    public static int getCacheLimitMB(com.winlator.xenvironment.RootFS rootFS) {
        try {
            org.json.JSONObject data = new org.json.JSONObject(FileUtils.readString(new File(rootFS.getRootDir(), "home/" + com.winlator.xenvironment.RootFS.USER + "/.container")));
            org.json.JSONObject extra = data.optJSONObject("extraData");
            return parseCacheLimit(extra != null ? extra.optString(CACHE_LIMIT_KEY, String.valueOf(DEFAULT_CACHE_LIMIT_MB)) : String.valueOf(DEFAULT_CACHE_LIMIT_MB));
        }
        catch (Exception ignored) {
            return DEFAULT_CACHE_LIMIT_MB;
        }
    }

    private static int parseCacheLimit(String value) {
        try {
            int parsed = Integer.parseInt(value);
            return Math.max(MIN_CACHE_LIMIT_MB, Math.min(MAX_CACHE_LIMIT_MB, parsed));
        }
        catch (NumberFormatException ignored) {
            return DEFAULT_CACHE_LIMIT_MB;
        }
    }

    public static void setCacheLimitMB(Container container, int value) {
        container.putExtra(CACHE_LIMIT_KEY, Math.max(MIN_CACHE_LIMIT_MB, Math.min(MAX_CACHE_LIMIT_MB, value)));
    }

    public static long availableMB(File path) {
        File probe = path;
        while (probe != null && !probe.exists()) probe = probe.getParentFile();
        if (probe == null) return 0;
        try {
            StatFs statFs = new StatFs(probe.getAbsolutePath());
            return (statFs.getAvailableBytes() / (1024L * 1024L));
        }
        catch (Exception ignored) {
            return 0;
        }
    }

    public static boolean hasCacheData(Container container) {
        File root = getRoot(container);
        String[] files = root.list();
        if (files == null) return false;
        for (String file : files) if (!FINGERPRINT_KEY.equals(file)) return true;
        return false;
    }

    public static boolean clearCache(Container container) {
        File root = getRoot(container);
        if (!root.exists() && !root.mkdirs()) return false;
        return FileUtils.clear(root);
    }

    public static String getSavedFingerprint(Container container) {
        return container.getExtra(FINGERPRINT_KEY, "");
    }

    public static void saveFingerprint(Container container) {
        container.putExtra(FINGERPRINT_KEY, fingerprint(container));
    }

    public static boolean cacheAffectingChanged(Container container, String candidateFingerprint) {
        String saved = getSavedFingerprint(container);
        if (saved.isEmpty()) saved = fingerprint(container);
        return !saved.equals(candidateFingerprint);
    }

    public static String fingerprint(Container container) {
        return fingerprintFor(container.getGraphicsDriver(), container.getGraphicsDriverConfig(),
                container.getDXWrapper(), container.getDXWrapperConfig(), container.getWineVersion(),
                container.getCPUList(true), container.getCPUListWoW64(true), container.getBox64Preset(),
                container.getEnvVars(), container.getWinComponents(), container.getExtra("box64LaunchFlags"));
    }

    public static String fingerprintFor(String graphicsDriver, String graphicsDriverConfig,
                                        String dxwrapper, String dxwrapperConfig, String wineVersion,
                                        String cpuList, String cpuListWoW64, String box64Preset,
                                        String envVars, String wincomponents, String box64LaunchFlags) {
        String input = RUNTIME_ID + "\n" + Build.MANUFACTURER + "\n" + Build.MODEL + "\n" +
                Build.HARDWARE + "\n" + Build.VERSION.SDK_INT + "\n" +
                value(graphicsDriver) + "\n" + value(graphicsDriverConfig) + "\n" +
                value(dxwrapper) + "\n" + value(dxwrapperConfig) + "\n" + value(wineVersion) + "\n" +
                value(cpuList) + "\n" + value(cpuListWoW64) + "\n" + value(box64Preset) + "\n" +
                value(envVars) + "\n" + value(wincomponents) + "\n" + value(box64LaunchFlags);
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(input.getBytes(StandardCharsets.UTF_8));
            StringBuilder result = new StringBuilder(digest.length * 2);
            for (byte b : digest) result.append(String.format("%02x", b & 0xff));
            return result.toString();
        }
        catch (NoSuchAlgorithmException e) {
            return input;
        }
    }

    private static String value(String value) {
        return value == null ? "" : value;
    }
}
JAVA

python3 - "$launcher" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
if 'import com.winlator.container.UPCManager;' not in s:
    s = s.replace('import com.winlator.core.Callback;\n', 'import com.winlator.core.Callback;\nimport com.winlator.container.UPCManager;\n', 1)
marker = '        envVars.put("ANDROID_SYSVSHM_SERVER", rootDir+UnixSocketConfig.SYSVSHM_SERVER_PATH);'
block = """        // UPC: isolate Box64 DynaCache under the active container rootfs.
        // The active rootfs is linked to the selected container by Winlator.
        File upcCacheDir = UPCManager.getBox64Dir(rootFS);
        if (!upcCacheDir.isDirectory()) upcCacheDir.mkdirs();
        envVars.put("BOX64_DYNACACHE", "1");
        envVars.put("BOX64_DYNACACHE_FOLDER", upcCacheDir.getPath());
        envVars.put("BOX64_DYNACACHE_LIMIT", String.valueOf(UPCManager.getCacheLimitMB(rootFS)));
        envVars.put("BOX64_DYNACACHE_COMPRESS", "1");
        envVars.put("BOX64_DYNACACHE_MIN", "30");

""" + marker
if 'BOX64_DYNACACHE_FOLDER' not in s:
    if marker not in s:
        raise SystemExit('upstream shared-memory marker not found')
    s = s.replace(marker, block, 1)

# Fix Box64 host startup: Android's dynamic linker must not resolve
# the host aarch64 box64 binary's DT_NEEDED "libc.so" against the
# guest GNU ld script at rootfs/usr/lib/libc.so (bad ELF magic 2f2a2047).
old_ld = '        envVars.put("LD_LIBRARY_PATH", rootFS.getLibDir().getPath());'
new_ld = '        // Prefer Android Bionic over the guest GNU ld script in /usr/lib/libc.so\n        envVars.put("LD_LIBRARY_PATH", "/system/lib64:/system/lib:" + rootFS.getLibDir().getPath());'
if old_ld in s:
    s = s.replace(old_ld, new_ld, 1)
elif '"/system/lib64:/system/lib:" + rootFS.getLibDir().getPath()' not in s:
    raise SystemExit('LD_LIBRARY_PATH line not found for Box64 linker fix')

# Wine ntdll.so lives under opt/wine/lib/wine/x86_64-unix. Upstream only
# puts lib/x86_64-linux-gnu on BOX64_LD_LIBRARY_PATH, so box64 can fail
# to resolve ntdll's DT_NEEDED deps → "Cannot dlopen(...ntdll.so)".
old_b64 = '        envVars.put("BOX64_LD_LIBRARY_PATH", rootDir+"/lib/x86_64-linux-gnu");'
new_b64 = (
    '        // Guest library search: wine unix libs first, then glibc multiarch.\n'
    '        String wineRoot = rootDir+rootFS.getWinePath();\n'
    '        envVars.put("BOX64_LD_LIBRARY_PATH", wineRoot+"/lib/wine/x86_64-unix:"+wineRoot+"/lib:"+rootDir+"/lib/x86_64-linux-gnu");\n'
    '        envVars.put("WINEDLLPATH", wineRoot+"/lib/wine");'
)
if old_b64 in s:
    s = s.replace(old_b64, new_b64, 1)
elif '/lib/wine/x86_64-unix' not in s:
    raise SystemExit('BOX64_LD_LIBRARY_PATH line not found for ntdll fix')

p.write_text(s)
PY

grep -q 'BOX64_DYNACACHE_FOLDER' "$launcher"
grep -q 'UPCManager' "$launcher"
grep -q '/system/lib64:/system/lib:' "$launcher"
grep -q 'x86_64-unix' "$launcher"
grep -q 'WINEDLLPATH' "$launcher"
