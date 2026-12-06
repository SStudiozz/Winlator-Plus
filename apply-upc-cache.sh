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
p=Path(sys.argv[1]); s=p.read_text()
if 'import com.winlator.container.UPCManager;' not in s:
    s=s.replace('import com.winlator.core.Callback;\n', 'import com.winlator.core.Callback;\nimport com.winlator.container.Container;\nimport com.winlator.container.UPCManager;\n')
old='''        // Windows Qt applications running through Wine must use Qt's Windows'''
new='''        // UPC: persist Box64 DynaCache per Wine container. Box64 validates the
        // generated native code; Winlator supplies an isolated, user-sized store.
        // XServerDisplayActivity activates the selected container at home/xuser.
        // Resolve that symlink through the active RootFS so this component does
        // not depend on a container accessor that is absent in Winlator 11.2.
        File upcCacheDir = UPCManager.getBox64Dir(rootFS);
        if (!upcCacheDir.isDirectory()) upcCacheDir.mkdirs();
        envVars.put("BOX64_DYNACACHE", "1");
        envVars.put("BOX64_DYNACACHE_FOLDER", upcCacheDir.getPath());
        envVars.put("BOX64_DYNACACHE_LIMIT", String.valueOf(UPCManager.getCacheLimitMB(rootFS)));
        envVars.put("BOX64_DYNACACHE_COMPRESS", "1");
        envVars.put("BOX64_DYNACACHE_MIN", "30");

        // Windows Qt applications running through Wine must use Qt's Windows'''
if old not in s: raise SystemExit('launcher insertion point not found')
s=s.replace(old,new,1)
p.write_text(s)
PY

python3 - "$layout" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
needle='''                    <TextView\n                        style="@style/FieldSetLabel"\n                        android:text="@string/box64" />\n                </FrameLayout>'''
replacement='''                    <TextView\n                        style="@style/FieldSetLabel"\n                        android:text="@string/box64" />\n                </FrameLayout>\n\n                <FrameLayout\n                    android:layout_width="match_parent"\n                    android:layout_height="wrap_content"\n                    android:layout_marginTop="8dp">\n                    <LinearLayout style="@style/FieldSet">\n                        <TextView\n                            android:layout_width="wrap_content"\n                            android:layout_height="wrap_content"\n                            android:text="@string/upc_cache_limit" />\n                        <EditText\n                            style="@style/EditText"\n                            android:id="@+id/ETUPCCacheLimit"\n                            android:layout_width="match_parent"\n                            android:layout_height="wrap_content"\n                            android:inputType="number" />\n                        <TextView\n                            android:layout_width="wrap_content"\n                            android:layout_height="wrap_content"\n                            android:text="@string/upc_cache_limit_hint" />\n                        <Button\n                            style="@style/ButtonNeutral"\n                            android:id="@+id/BTUPCClearCache"\n                            android:layout_width="match_parent"\n                            android:layout_height="wrap_content"\n                            android:text="@string/upc_clear_cache" />\n                    </LinearLayout>\n                    <TextView\n                        style="@style/FieldSetLabel"\n                        android:text="@string/upc" />\n                </FrameLayout>'''
if needle not in s: raise SystemExit('layout insertion point not found')
s=s.replace(needle,replacement,1)
p.write_text(s)
PY

python3 - "$strings" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
needle='''    <string name="enable_box64_dynacache">Enable Box64 dynamic cache</string>'''
replacement='''    <string name="enable_box64_dynacache">Enable Box64 dynamic cache</string>
    <string name="upc">UPC</string>
    <string name="upc_cache_limit">Box64 cache limit MB</string>
    <string name="upc_cache_limit_hint">Use 1 to 2560 MB</string>
    <string name="upc_clear_cache">Clear UPC cache</string>
    <string name="upc_cache_limit_invalid">Use a cache limit from 1 to 2560 MB</string>
    <string name="upc_cache_limit_storage">The cache limit is larger than available storage</string>
    <string name="upc_cache_clear_failed">The UPC cache could not be cleared</string>
    <string name="upc_cache_incompatible">These settings require clearing the existing UPC cache before saving</string>
    <string name="upc_clear_and_save">Clear cache and save</string>
    <string name="upc_dont_save">Do not save</string>'''
if needle not in s: raise SystemExit('strings insertion point not found')
s=s.replace(needle,replacement,1)
p.write_text(s)
PY

python3 - "$detail" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
# imports
if 'import com.winlator.container.UPCManager;' not in s:
    s=s.replace('import com.winlator.container.GraphicsDrivers;\n', 'import com.winlator.container.GraphicsDrivers;\nimport com.winlator.container.UPCManager;\n')
# load/cache clear controls
needle='''        final EditText etAllocatorArenaMax = view.findViewById(R.id.ETAllocatorArenaMax);\n        etAllocatorArenaMax.setText(isEditMode() ? container.getExtra("allocatorArenaMax") : "");'''
replacement='''        final EditText etAllocatorArenaMax = view.findViewById(R.id.ETAllocatorArenaMax);\n        etAllocatorArenaMax.setText(isEditMode() ? container.getExtra("allocatorArenaMax") : "");\n        final EditText etUPCCacheLimit = view.findViewById(R.id.ETUPCCacheLimit);\n        etUPCCacheLimit.setText(String.valueOf(isEditMode() ? UPCManager.getCacheLimitMB(container) : UPCManager.DEFAULT_CACHE_LIMIT_MB));\n        view.findViewById(R.id.BTUPCClearCache).setOnClickListener((button) -> {\n            if (!isEditMode()) return;\n            ContentDialog.confirm(context, R.string.upc_cache_incompatible, () -> {\n                if (UPCManager.clearCache(container)) AppUtils.showToast(context, R.string.clear_cache);\n                else AppUtils.showToast(context, R.string.upc_cache_clear_failed);\n            });\n        });'''
if needle not in s: raise SystemExit('detail load insertion point not found')
s=s.replace(needle,replacement,1)
# collect and validate limit after game priority
needle='''                String gameResourcePriority = String.valueOf(sGameResourcePriority.getSelectedItemPosition());\n\n                if (isEditMode()) {'''
replacement='''                String gameResourcePriority = String.valueOf(sGameResourcePriority.getSelectedItemPosition());\n                final int upcCacheLimitMB;\n                try { upcCacheLimitMB = Integer.parseInt(etUPCCacheLimit.getText().toString().trim()); }\n                catch (NumberFormatException e) { AppUtils.showToast(context, R.string.upc_cache_limit_invalid); return; }\n                if (upcCacheLimitMB < UPCManager.MIN_CACHE_LIMIT_MB || upcCacheLimitMB > UPCManager.MAX_CACHE_LIMIT_MB) {\n                    AppUtils.showToast(context, R.string.upc_cache_limit_invalid); return;\n                }\n                File storageProbe = isEditMode() ? container.getRootDir() : getActivity().getFilesDir();\n                if (UPCManager.availableMB(storageProbe) < upcCacheLimitMB) {\n                    AppUtils.showToast(context, R.string.upc_cache_limit_storage); return;\n                }\n\n                final String candidateFingerprint = UPCManager.fingerprintFor(graphicsDriver, graphicsDriverConfig, dxwrapper, dxwrapperConfig,\n                        isEditMode() ? container.getWineVersion() : WineInfo.MAIN_WINE_INFO.identifier(), cpuList, cpuListWoW64, box64Preset,\n                        envVars, wincomponents, box64LaunchFlags);\n                Runnable applyChanges = () -> {\n                    try {\n                if (isEditMode()) {'''
if needle not in s: raise SystemExit('detail save insertion point not found')
s=s.replace(needle,replacement,1)
# existing save add cache limit/fingerprint
needle='''                    container.putExtra("allocatorArenaMax", !allocatorArenaMax.isEmpty() ? allocatorArenaMax : null);\n                    container.putExtra("gameResourcePriority", gameResourcePriority);\n                    container.saveData();'''
replacement='''                    container.putExtra("allocatorArenaMax", !allocatorArenaMax.isEmpty() ? allocatorArenaMax : null);\n                    container.putExtra("gameResourcePriority", gameResourcePriority);\n                    UPCManager.setCacheLimitMB(container, upcCacheLimitMB);\n                    UPCManager.saveFingerprint(container);\n                    container.saveData();'''
if needle not in s: raise SystemExit('existing save insertion point not found')
s=s.replace(needle,replacement,1)
# new data cache limit
needle='''                    data.put("gameResourcePriority", gameResourcePriority);\n\n                    if (wineInfos.size() > 1) {'''
replacement='''                    data.put("gameResourcePriority", gameResourcePriority);\n                    org.json.JSONObject upcExtras = new org.json.JSONObject();\n                    upcExtras.put("upcCacheLimitMB", upcCacheLimitMB);\n                    data.put("extraData", upcExtras);\n\n                    if (wineInfos.size() > 1) {'''
if needle not in s: raise SystemExit('new data insertion point not found')
s=s.replace(needle,replacement,1)
# after created callback save fingerprint
needle='''                            this.container = container;\n                            saveWineRegistryKeys(view);'''
replacement='''                            this.container = container;\n                            UPCManager.saveFingerprint(container);\n                            container.saveData();\n                            saveWineRegistryKeys(view);'''
if needle not in s: raise SystemExit('new callback insertion point not found')
s=s.replace(needle,replacement,1)
# close lambda and gate before catch
needle='''                }\n            }\n            catch (JSONException e) {}'''
replacement='''                }\n                    }\n                    catch (JSONException e) {}\n                };\n                if (isEditMode() && UPCManager.cacheAffectingChanged(container, candidateFingerprint) && UPCManager.hasCacheData(container)) {\n                    ContentDialog.showSelectionList(context, R.string.upc_cache_incompatible,\n                            new String[]{getString(R.string.upc_clear_and_save), getString(R.string.upc_dont_save)}, false, (positions) -> {\n                                if (!positions.isEmpty() && positions.get(0) == 0) {\n                                    if (UPCManager.clearCache(container)) applyChanges.run();\n                                    else AppUtils.showToast(context, R.string.upc_cache_clear_failed);\n                                }\n                            });\n                }\n                else applyChanges.run();'''
if needle not in s: raise SystemExit('detail lambda close insertion point not found')
s=s.replace(needle,replacement,1)
# The original listener wrapped JSON writes in an outer try/catch. Those writes
# now execute inside applyChanges, whose handler is already generated above.
s=s.replace("view.findViewById(R.id.BTConfirm).setOnClickListener((v) -> {\n            try {\n", "view.findViewById(R.id.BTConfirm).setOnClickListener((v) -> {\n", 1)
p.write_text(s)
PY

# Ensure the patch has all expected symbols and no accidental tabs.
grep -q 'BOX64_DYNACACHE_FOLDER' "$launcher"
grep -q 'ETUPCCacheLimit' "$layout"
grep -q 'cacheAffectingChanged' "$detail"
grep -q 'class UPCManager' "$java_root/container/UPCManager.java"
! grep -RIn $'\t' "$java_root/container/UPCManager.java" "$detail" "$launcher" "$layout"
echo "Applied full UPC cache controls to $root"
