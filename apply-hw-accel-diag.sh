#!/usr/bin/env bash
# Structured HW-accel diagnostics: every failure logs WHEN / WHY / HOW / FIX.
set -euo pipefail
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
xs="$root/app/app/src/main/java/com/winlator/XServerDisplayActivity.java"
guest="$root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
test -f "$xs"

python3 - "$xs" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
t = p.read_text()
if "WINLATOR_HW_DIAG_V2" in t:
    print("HW diag v2 already present")
    raise SystemExit(0)
if "applyNativeVulkanHwEnv" not in t:
    raise SystemExit("run apply-hw-accel-harden.sh first")

lines = t.splitlines(keepends=True)
start = end = None
for i, l in enumerate(lines):
    if "private void applyNativeVulkanHwEnv(EnvVars envVars, File rootDir)" in l:
        start = i
        if i > 0 and "WINLATOR_HW_ACCEL" in lines[i - 1]:
            start = i - 1
    if start is not None and end is None and i > start and "private void extractGraphicsDriverFiles" in l:
        end = i
        break
if start is None or end is None:
    raise SystemExit("cannot locate applyNativeVulkanHwEnv block")

new_helper = r'''    /** Marker: WINLATOR_HW_ACCEL_HARDENED + WINLATOR_HW_DIAG_V2 */
    private void applyNativeVulkanHwEnv(EnvVars envVars, File rootDir) {
        final String TAG = "WinlatorHW";
        android.util.Log.i(TAG, "WHEN=icd_select phase=applyNativeVulkanHwEnv root=" + rootDir.getAbsolutePath());

        envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
        envVars.remove("MESA_LOADER_DRIVER_OVERRIDE");
        envVars.put("VK_LAYER_PATH", "");
        envVars.put("VK_INSTANCE_LAYERS", "");
        envVars.put("VK_LOADER_LAYERS_ENABLE", "0");
        envVars.put("ANGLE_FORCE_VULKAN_VALIDATION", "0");

        File icdDir = new File(rootDir, "usr/share/vulkan/icd.d");
        File libDirVk = new File(rootDir, "usr/lib");
        File freedreno = new File(icdDir, "freedreno_icd.aarch64.json");
        File turnip = new File(icdDir, "turnip_icd.aarch64.json");
        File vortek = new File(icdDir, "vortek_icd.aarch64.json");
        File libFreedreno = new File(libDirVk, "libvulkan_freedreno.so");
        File libVortek = new File(libDirVk, "libvulkan_vortek.so");

        android.util.Log.i(TAG, "WHEN=icd_probe HOW=scan_files"
                + " icdDir_exists=" + icdDir.isDirectory()
                + " freedreno_json=" + freedreno.isFile()
                + " turnip_json=" + turnip.isFile()
                + " vortek_json=" + vortek.isFile()
                + " libvulkan_freedreno=" + libFreedreno.isFile()
                + " libvulkan_vortek=" + libVortek.isFile());

        if (freedreno.isFile()) {
            envVars.put("VK_ICD_FILENAMES", freedreno.getAbsolutePath());
            android.util.Log.i(TAG, "WHEN=icd_select RESULT=OK WHY=found_freedreno_json HOW=VK_ICD_FILENAMES=" + freedreno.getAbsolutePath());
        } else if (turnip.isFile()) {
            envVars.put("VK_ICD_FILENAMES", turnip.getAbsolutePath());
            android.util.Log.i(TAG, "WHEN=icd_select RESULT=OK WHY=found_turnip_json HOW=VK_ICD_FILENAMES=" + turnip.getAbsolutePath());
        } else if (vortek.isFile()) {
            envVars.put("VK_ICD_FILENAMES", vortek.getAbsolutePath());
            android.util.Log.i(TAG, "WHEN=icd_select RESULT=OK WHY=found_vortek_json HOW=VK_ICD_FILENAMES=" + vortek.getAbsolutePath());
        } else {
            envVars.remove("VK_ICD_FILENAMES");
            if (libFreedreno.isFile() || libVortek.isFile()) {
                android.util.Log.e(TAG, "WHEN=icd_select RESULT=FAIL_PARTIAL"
                        + " WHY=vulkan_so_present_but_icd_json_missing"
                        + " HOW=loader_cannot_use_guest_driver_without_json"
                        + " FIX=re-extract Turnip/Vortek so usr/share/vulkan/icd.d/*.json exists"
                        + " lib_freedreno=" + libFreedreno.isFile()
                        + " lib_vortek=" + libVortek.isFile());
            } else {
                android.util.Log.w(TAG, "WHEN=icd_select RESULT=FALLBACK"
                        + " WHY=no_guest_icd_json_and_no_guest_libvulkan"
                        + " HOW=using_android_system_vulkan_loader"
                        + " NOTE=OK_on_Mali_with_Vortek_later; on_Adreno_Turnip_extract_may_have_failed");
            }
        }

        envVars.remove("GALLIUM_DRIVER");
        String galliumSoft = envVars.get("GALLIUM_DRIVER");
        if (galliumSoft != null && (galliumSoft.contains("llvmpipe") || galliumSoft.contains("softpipe") || galliumSoft.contains("swr"))) {
            envVars.remove("GALLIUM_DRIVER");
            android.util.Log.e(TAG, "WHEN=software_guard RESULT=BLOCKED"
                    + " WHY=GALLIUM_DRIVER_was_software (" + galliumSoft + ")"
                    + " HOW=removed_env_to_prevent_CPU_rasterizer");
        }
    }

    /** Structured HW-accel report: WHEN/WHY/HOW for every success and failure. */
    private void reportHardwareAccelerationStatus(EnvVars envVars) {
        final String TAG = "WinlatorHW";
        try {
            String vkDriver = (graphicsDriver != null && graphicsDriver.length > 0) ? graphicsDriver[0] : "?";
            String glDriver = (graphicsDriver != null && graphicsDriver.length > 1) ? graphicsDriver[1] : "?";
            String dx = dxwrapper != null ? dxwrapper : "?";
            String icd = envVars.get("VK_ICD_FILENAMES");
            String gallium = envVars.get("GALLIUM_DRIVER");
            String anglePlat = envVars.get("ANGLE_DEFAULT_PLATFORM");
            String libglSoft = envVars.get("LIBGL_ALWAYS_SOFTWARE");
            String fallback = envVars.get("WINLATOR_GL_FALLBACK");
            String fallbackReason = envVars.get("WINLATOR_GL_FALLBACK_REASON");

            android.util.Log.i(TAG, "WHEN=session_start RESULT=SUMMARY"
                    + " vulkan_driver=" + vkDriver
                    + " opengl_driver=" + glDriver
                    + " dx_wrapper=" + dx
                    + " VK_ICD_FILENAMES=" + (icd != null ? icd : "(system)")
                    + " GALLIUM_DRIVER=" + (gallium != null ? gallium : "(none)")
                    + " ANGLE_DEFAULT_PLATFORM=" + (anglePlat != null ? anglePlat : "(none)")
                    + " LIBGL_ALWAYS_SOFTWARE=" + (libglSoft != null ? libglSoft : "(unset)"));

            try {
                int vk = com.winlator.core.GPUHelper.vkGetApiVersion();
                int major = com.winlator.core.GPUHelper.vkVersionMajor(vk);
                int minor = com.winlator.core.GPUHelper.vkVersionMinor(vk);
                android.util.Log.i(TAG, "WHEN=vk_probe RESULT=OK HOW=GPUHelper.vkGetApiVersion api=" + major + "." + minor);
                if (major < 1 || (major == 1 && minor < 1)) {
                    android.util.Log.e(TAG, "WHEN=vk_probe RESULT=FAIL"
                            + " WHY=vulkan_api_below_1_1 (" + major + "." + minor + ")"
                            + " HOW=DXVK/ANGLE_Vulkan_need_at_least_1.1"
                            + " FIX=update_device_or_use_WineD3D_VirGL_for_old_GLES_only");
                }
            } catch (Throwable e) {
                android.util.Log.e(TAG, "WHEN=vk_probe RESULT=FAIL"
                        + " WHY=vkGetApiVersion_threw"
                        + " HOW=" + e.getClass().getSimpleName() + ": " + e.getMessage()
                        + " FIX=device_has_no_usable_Vulkan_or_loader_broken");
            }

            if ("1".equals(libglSoft)) {
                android.util.Log.e(TAG, "WHEN=path_check RESULT=FAIL"
                        + " WHY=LIBGL_ALWAYS_SOFTWARE=1"
                        + " HOW=Mesa/GL_forced_to_CPU"
                        + " FIX=unset_LIBGL_ALWAYS_SOFTWARE_in_container_env");
            }

            if (gallium != null && (gallium.contains("llvmpipe") || gallium.contains("softpipe") || gallium.contains("swr") || gallium.contains("virpipe"))) {
                if (gallium.contains("virpipe")) {
                    android.util.Log.w(TAG, "WHEN=path_check RESULT=WEAK"
                            + " WHY=GALLIUM_DRIVER=virpipe (VirGL)"
                            + " HOW=OpenGL_is_virtualized_not_native_Turnip_DXVK_path"
                            + " FIX=for_max_HW_use_Turnip+DXVK_on_Adreno_or_Gladio_Zink_ANGLE");
                } else {
                    android.util.Log.e(TAG, "WHEN=path_check RESULT=FAIL"
                            + " WHY=software_gallium_driver (" + gallium + ")"
                            + " HOW=CPU_rasterizer_active"
                            + " FIX=select_Zink_Gladio_or_ANGLE_and_real_Vulkan_driver");
                }
            }

            if (glDriver != null && glDriver.equals(GraphicsDrivers.ANGLE)) {
                if (anglePlat == null || !anglePlat.equalsIgnoreCase("vulkan")) {
                    android.util.Log.e(TAG, "WHEN=angle_check RESULT=FAIL"
                            + " WHY=ANGLE_selected_but_ANGLE_DEFAULT_PLATFORM_not_vulkan (was=" + anglePlat + ")"
                            + " HOW=ANGLE_may_use_swiftshader_or_gl_software"
                            + " FIX=set_ANGLE_DEFAULT_PLATFORM=vulkan");
                } else {
                    android.util.Log.i(TAG, "WHEN=angle_check RESULT=OK WHY=ANGLE_DEFAULT_PLATFORM=vulkan HOW=GLES_to_Vulkan_translation_enabled");
                }
            }

            if (glDriver != null && glDriver.equals(GraphicsDrivers.ZINK)) {
                if (gallium == null || !gallium.equals("zink")) {
                    android.util.Log.e(TAG, "WHEN=zink_check RESULT=FAIL"
                            + " WHY=Zink_selected_but_GALLIUM_DRIVER_not_zink (was=" + gallium + ")"
                            + " HOW=OpenGL_will_not_hit_Vulkan_via_Zink"
                            + " FIX=ensure_extractGraphicsDriverFiles_sets_GALLIUM_DRIVER=zink");
                } else {
                    android.util.Log.i(TAG, "WHEN=zink_check RESULT=OK WHY=GALLIUM_DRIVER=zink HOW=OpenGL_on_Vulkan");
                }
            }

            if (vkDriver != null && vkDriver.equals(GraphicsDrivers.TURNIP)) {
                if (icd == null || icd.isEmpty()) {
                    android.util.Log.e(TAG, "WHEN=turnip_check RESULT=FAIL"
                            + " WHY=Turnip_selected_but_VK_ICD_FILENAMES_empty"
                            + " HOW=guest_Turnip_ICD_json_missing_after_extract"
                            + " FIX=reinstall_container_image_or_re-select_Turnip_to_re-extract_driver");
                } else {
                    android.util.Log.i(TAG, "WHEN=turnip_check RESULT=OK WHY=Turnip_with_ICD HOW=" + icd);
                }
            }

            if (fallback != null && !fallback.isEmpty()) {
                android.util.Log.w(TAG, "WHEN=gl_fallback RESULT=CHANGED"
                        + " WHY=" + (fallbackReason != null ? fallbackReason : "unspecified")
                        + " HOW=opengl_driver_now=" + fallback
                        + " NOTE=original_GL_path_was_unsafe_or_unsupported");
            }

            boolean soft = "1".equals(libglSoft)
                    || (gallium != null && (gallium.contains("llvmpipe") || gallium.contains("softpipe")));
            boolean weak = gallium != null && gallium.contains("virpipe");
            if (soft) {
                android.util.Log.e(TAG, "WHEN=verdict RESULT=NO_HW_ACCEL"
                        + " WHY=software_rasterizer_active"
                        + " HOW=fix_LIBGL_or_GALLIUM_above"
                        + " ACTION=change_graphics_driver_and_restart_container");
                System.err.println("[WinlatorHW] VERDICT=NO_HW_ACCEL — software rasterizer active");
            } else if (weak) {
                android.util.Log.w(TAG, "WHEN=verdict RESULT=PARTIAL_HW"
                        + " WHY=VirGL_virtualized_GL"
                        + " HOW=GPU_used_indirectly_via_virpipe"
                        + " ACTION=prefer_Turnip+DXVK_or_Gladio_ANGLE_for_stronger_HW");
                System.err.println("[WinlatorHW] VERDICT=PARTIAL_HW — VirGL path");
            } else {
                android.util.Log.i(TAG, "WHEN=verdict RESULT=HW_PATH_CONFIGURED"
                        + " WHY=no_software_rasterizer_detected_in_env"
                        + " HOW=vk=" + vkDriver + " gl=" + glDriver + " dx=" + dx
                        + " NOTE=if_still_slow_check_DXVK_HUD_and_device_GPU_family_mismatch");
                System.err.println("[WinlatorHW] VERDICT=HW_PATH_CONFIGURED vk=" + vkDriver + " gl=" + glDriver + " dx=" + dx);
            }
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=report RESULT=FAIL WHY=exception HOW=" + e.getMessage(), e);
        }
    }

'''

lines = lines[:start] + [new_helper] + lines[end:]
t = "".join(lines)

t = t.replace(
    'android.util.Log.i("WinlatorHW", "OpenGL path=Zink (Vulkan GL)");',
    'android.util.Log.i("WinlatorHW", "WHEN=opengl_case RESULT=OK WHY=Zink_selected HOW=GALLIUM_DRIVER=zink (OpenGL→Vulkan)");',
)
t = t.replace(
    'android.util.Log.i("WinlatorHW", "OpenGL path=Gladio (native GLES)");',
    'android.util.Log.i("WinlatorHW", "WHEN=opengl_case RESULT=OK WHY=Gladio_selected HOW=native_GLES_bridge no_GALLIUM");',
)
t = t.replace(
    'android.util.Log.i("WinlatorHW", "OpenGL path=ANGLE Vulkan");',
    'android.util.Log.i("WinlatorHW", "WHEN=opengl_case RESULT=OK WHY=ANGLE_selected HOW=ANGLE_DEFAULT_PLATFORM=vulkan GLES→Vulkan");',
)
if "case GraphicsDrivers.VIRGL:" in t and "WHEN=opengl_case RESULT=WEAK WHY=VirGL" not in t:
    t = t.replace(
        "case GraphicsDrivers.VIRGL:",
        'case GraphicsDrivers.VIRGL:\n                android.util.Log.w("WinlatorHW", "WHEN=opengl_case RESULT=WEAK WHY=VirGL_selected HOW=GALLIUM_DRIVER=virpipe (virtualized, not full native HW)");',
        1,
    )
if 'envVars.put("WINLATOR_GL_FALLBACK", fallback);' in t and "WHEN=gl_fallback RESULT=CHANGED" not in t:
    t = t.replace(
        'envVars.put("WINLATOR_GL_FALLBACK", fallback);',
        'envVars.put("WINLATOR_GL_FALLBACK", fallback);\n        android.util.Log.w("WinlatorHW", "WHEN=gl_fallback RESULT=CHANGED WHY=" + reason + " HOW=switched_opengl_to=" + fallback);',
        1,
    )

if "reportHardwareAccelerationStatus(envVars)" not in t:
    lines = t.splitlines(keepends=True)
    ex = next(i for i, l in enumerate(lines) if "private void extractGraphicsDriverFiles()" in l)
    depth = 0
    ex_end = None
    for i in range(ex, len(lines)):
        depth += lines[i].count("{") - lines[i].count("}")
        if i > ex and depth == 0:
            ex_end = i
            break
    if ex_end is None:
        raise SystemExit("extractGraphicsDriverFiles end not found")
    lines.insert(ex_end, "        reportHardwareAccelerationStatus(envVars);\n")
    t = "".join(lines)

p.write_text(t)
assert "WINLATOR_HW_DIAG_V2" in p.read_text()
assert "NO_HW_ACCEL" in p.read_text()
print("OK: HW diag v2 applied to", p)
PY

if [ -f "$guest" ]; then
python3 - "$guest" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
t = p.read_text()
if "WINLATOR_CEF_HW_DIAG_V2" in t:
    print("CEF diag already present"); raise SystemExit(0)
needle = "private void applyCefHardwareAccelerationEnv(EnvVars envVars, String guestExecutable) {"
if needle in t:
    t = t.replace(needle, needle + '\n        // Marker: WINLATOR_CEF_HW_DIAG_V2\n        android.util.Log.i("WinlatorCEF", "WHEN=cef_hw_start guest=" + guestExecutable);', 1)
t = t.replace(
    'android.util.Log.w("WinlatorCEF", "SwiftShader banned (WINLATOR_CEF_NO_SWIFTSHADER)");',
    'android.util.Log.e("WinlatorCEF", "WHEN=cef_hw RESULT=BLOCKED_SOFTWARE WHY=SwiftShader_requested HOW=CPU_Vulkan_renderer FIX=use_ANGLE_Vulkan_or_device_GPU");',
)
if "WHEN=cef_hw RESULT=OK" not in t and "WINLATOR_CEF_USE_ANGLE" in t:
    t = t.replace(
        'envVars.put("WINLATOR_CEF_USE_ANGLE", useAngle);',
        'envVars.put("WINLATOR_CEF_USE_ANGLE", useAngle);\n'
        '        android.util.Log.i("WinlatorCEF", "WHEN=cef_hw RESULT=OK WHY=args_injected use-angle=" + useAngle\n'
        '                + " ANGLE_PLATFORM=" + envVars.get("ANGLE_DEFAULT_PLATFORM")\n'
        '                + " INPROCESSGPU=" + envVars.get("BOX64_INPROCESSGPU"));',
        1,
    )
p.write_text(t)
print("OK: CEF HW diag on", p)
PY
fi
echo "apply-hw-accel-diag done"
