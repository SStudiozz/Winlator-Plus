#!/usr/bin/env bash
# Harden ANGLE / Zink / Gladio for real hardware GPU paths.
# - Prefer native / Turnip Vulkan ICD (never SwiftShader/lavapipe)
# - Strip software-GL and validation layers
# - Do NOT strengthen VirGL (intentionally left alone)
set -euo pipefail

root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
xs="$root/app/app/src/main/java/com/winlator/XServerDisplayActivity.java"
test -f "$xs"

python3 - "$xs" <<'PY'
import re, sys
from pathlib import Path

p = Path(sys.argv[1])
t = p.read_text()

if "WINLATOR_HW_ACCEL_HARDENED" in t:
    print("HW accel harden already present")
    raise SystemExit(0)

helper = r'''
    /** Marker: WINLATOR_HW_ACCEL_HARDENED — prefer real GPU, never software ICD. */
    private void applyNativeVulkanHwEnv(EnvVars envVars, File rootDir) {
        // Force hardware GL/Vulkan; block classic software fallbacks
        envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
        // Do not override loader with software drivers
        envVars.remove("MESA_LOADER_DRIVER_OVERRIDE");
        // No validation layers (kill perf / can force software paths)
        envVars.put("VK_LAYER_PATH", "");
        envVars.put("VK_INSTANCE_LAYERS", "");
        envVars.put("VK_LOADER_LAYERS_ENABLE", "0");
        envVars.put("ANGLE_FORCE_VULKAN_VALIDATION", "0");
        // Prefer guest ICD dir if Turnip/Freedreno JSON exists; else system loader
        File icdDir = new File(rootDir, "usr/share/vulkan/icd.d");
        File freedreno = new File(icdDir, "freedreno_icd.aarch64.json");
        File turnip = new File(icdDir, "turnip_icd.aarch64.json");
        File vortek = new File(icdDir, "vortek_icd.aarch64.json");
        if (freedreno.isFile()) {
            envVars.put("VK_ICD_FILENAMES", freedreno.getAbsolutePath());
            android.util.Log.i("WinlatorHW", "VK_ICD=freedreno " + freedreno.getAbsolutePath());
        } else if (turnip.isFile()) {
            envVars.put("VK_ICD_FILENAMES", turnip.getAbsolutePath());
            android.util.Log.i("WinlatorHW", "VK_ICD=turnip " + turnip.getAbsolutePath());
        } else if (vortek.isFile()) {
            // Vortek is still a real device path on non-Adreno; better than SwiftShader
            envVars.put("VK_ICD_FILENAMES", vortek.getAbsolutePath());
            android.util.Log.i("WinlatorHW", "VK_ICD=vortek " + vortek.getAbsolutePath());
        } else {
            // Let the Android Vulkan loader pick the device ICD — do NOT point at SwiftShader
            envVars.remove("VK_ICD_FILENAMES");
            android.util.Log.i("WinlatorHW", "VK_ICD=system loader (no guest ICD json yet)");
        }
        // Never enable lavapipe / llvmpipe / softpipe via env
        envVars.remove("GALLIUM_DRIVER"); // callers re-set zink when needed
        String gallium = envVars.get("GALLIUM_DRIVER");
        if (gallium != null && (gallium.contains("llvmpipe") || gallium.contains("softpipe") || gallium.contains("swr"))) {
            envVars.remove("GALLIUM_DRIVER");
        }
    }

'''

anchor = "private void extractGraphicsDriverFiles()"
if anchor not in t:
    raise SystemExit("extractGraphicsDriverFiles not found")
if "applyNativeVulkanHwEnv" not in t:
    t = t.replace(anchor, helper + "\n    " + anchor, 1)

root_decl = "File rootDir = rootFS.getRootDir();"
if root_decl in t and "applyNativeVulkanHwEnv(envVars, rootDir);" not in t:
    t = t.replace(
        root_decl,
        root_decl + "\n        applyNativeVulkanHwEnv(envVars, rootDir);",
        1,
    )

zink_new = r'''case GraphicsDrivers.ZINK:
                envVars.put("GALLIUM_DRIVER", "zink");
                envVars.put("ZINK_CONTEXT_THREADED", "1");
                envVars.put("ZINK_DESCRIPTORS", "auto");
                envVars.put("MESA_VK_WSI_PRESENT_MODE", "mailbox");
                envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
                // Hardware only — never force software rasterizer under Zink
                envVars.remove("LIBGL_ALWAYS_SOFTWARE");
                envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
                if (graphicsDriver[0].equals(GraphicsDrivers.VORTEK)) {
                    envVars.put("MESA_GL_VERSION_OVERRIDE", "3.3");
                }
                android.util.Log.i("WinlatorHW", "OpenGL path=Zink (Vulkan GL)");

                if (changed) TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, this, "graphics_driver/zink-"+DefaultVersion.ZINK+".tzst", rootDir);
                break;'''

t2, n = re.subn(
    r'case GraphicsDrivers\.ZINK:\s*.*?break;',
    zink_new,
    t,
    count=1,
    flags=re.S,
)
if n != 1:
    raise SystemExit(f"ZINK case replace failed ({n})")
t = t2

gladio_new = r'''case GraphicsDrivers.GLADIO:
                envVars.put("GLADIO_NO_ERROR", "1");
                envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
                // Gladio is native GLES bridge — do not set GALLIUM_DRIVER / virpipe
                envVars.remove("GALLIUM_DRIVER");
                envVars.remove("VIRGL_SERVER_PATH");
                android.util.Log.i("WinlatorHW", "OpenGL path=Gladio (native GLES)");

                if (changed || MainActivity.DEBUG_MODE) TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, this, "graphics_driver/gladio-"+DefaultVersion.GLADIO+".tzst", rootDir);
                break;'''

t2, n = re.subn(
    r'case GraphicsDrivers\.GLADIO:\s*.*?break;',
    gladio_new,
    t,
    count=1,
    flags=re.S,
)
if n != 1:
    raise SystemExit(f"GLADIO case replace failed ({n})")
t = t2

angle_new = r'''case GraphicsDrivers.ANGLE: {
                envVars.put("ANGLE_DEFAULT_PLATFORM", "vulkan");
                envVars.put("ANGLE_FORCE_VULKAN_VALIDATION", "0");
                envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
                // ANGLE owns EGL/GLES — Mesa Gallium must not intercept
                envVars.remove("GALLIUM_DRIVER");
                envVars.remove("VIRGL_SERVER_PATH");
                String angleLib = rootDir.getPath() + "/usr/lib/angle";
                String ld = envVars.get("LD_LIBRARY_PATH");
                if (ld == null || ld.isEmpty()) {
                    envVars.put("LD_LIBRARY_PATH", angleLib);
                } else if (!ld.contains("/usr/lib/angle")) {
                    envVars.put("LD_LIBRARY_PATH", angleLib + ":" + ld);
                }
                try {
                    int vk = com.winlator.core.GPUHelper.vkGetApiVersion();
                    int major = com.winlator.core.GPUHelper.vkVersionMajor(vk);
                    int minor = com.winlator.core.GPUHelper.vkVersionMinor(vk);
                    if (major < 1 || (major == 1 && minor < 1)) {
                        android.util.Log.w("WinlatorANGLE",
                            "Vulkan API " + major + "." + minor + " < 1.1 — reduced ANGLE features");
                        envVars.put("ANGLE_FEATURE_OVERRIDES_DISABLED",
                            "SupportsDepthClipControl,SupportsPrimitiveTopologyListRestart");
                    } else {
                        android.util.Log.i("WinlatorANGLE", "Vulkan API " + major + "." + minor + " OK for ANGLE");
                    }
                } catch (Throwable e) {
                    android.util.Log.w("WinlatorANGLE", "vkGetApiVersion: " + e.getMessage());
                }
                android.util.Log.i("WinlatorHW", "OpenGL path=ANGLE Vulkan");
                if (changed) {
                    TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, this,
                        "graphics_driver/angle-"+DefaultVersion.ANGLE+".tzst", rootDir);
                }
                applyNativeVulkanHwEnv(envVars, rootDir);
                envVars.put("ANGLE_DEFAULT_PLATFORM", "vulkan");
                envVars.remove("GALLIUM_DRIVER");
                break;
            }'''

t2, n = re.subn(
    r'case GraphicsDrivers\.ANGLE:\s*\{.*?\bbreak;\s*\}',
    angle_new,
    t,
    count=1,
    flags=re.S,
)
if n != 1:
    t2, n = re.subn(
        r'case GraphicsDrivers\.ANGLE:.*?break;',
        angle_new,
        t,
        count=1,
        flags=re.S,
    )
if n != 1:
    raise SystemExit(f"ANGLE case replace failed ({n})")
t = t2

turnip_snip = "GeneralComponents.extractFile(GeneralComponents.Type.TURNIP, this, version, DefaultVersion.TURNIP);"
if turnip_snip in t and "applyNativeVulkanHwEnv(envVars, rootDir); // after Turnip" not in t:
    t = t.replace(
        turnip_snip,
        turnip_snip
        + "\n                applyNativeVulkanHwEnv(envVars, rootDir); // after Turnip",
        1,
    )

p.write_text(t)
assert "WINLATOR_HW_ACCEL_HARDENED" in p.read_text()
assert "applyNativeVulkanHwEnv" in p.read_text()
print("OK: hardened ANGLE + Zink + Gladio in", p)
PY

echo "apply-hw-accel-harden done"
