#!/usr/bin/env bash
# CEF hardware WebGL via Box64 — safe inject (never assign/return void)
set -euo pipefail
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
java="$root/app/app/src/main/java/com/winlator"
assets="$root/app/app/src/main/assets"
box64rc="$assets/box64/default.box64rc"
launcher="$java/xenvironment/components/GuestProgramLauncherComponent.java"
xs="$java/XServerDisplayActivity.java"

GPU_ARGS='--ignore-gpu-blocklist --enable-gpu-rasterization --enable-webgl --enable-webgl2 --use-angle=gl --enable-features=CanvasOopRasterization,SharedArrayBuffer --disable-features=RendererCodeIntegrity --disable-gpu-sandbox --disable-seccomp-filter-sandbox'

if [ -f "$box64rc" ] && ! grep -q 'WINLATOR_CEF_HW_ACCEL' "$box64rc"; then
  cat >> "$box64rc" << EOF

# --- WINLATOR_CEF_HW_ACCEL ---
[libcef.dll]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_DYNAREC_CALLRET=0
BOX64_DYNAREC_FASTNAN=0
BOX64_DYNAREC_FASTROUND=0
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[chrome.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_INSERT_ARGS=${GPU_ARGS}
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[chrome_proxy.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_INPROCESSGPU=1
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[msedge.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_INSERT_ARGS=${GPU_ARGS}
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[msedgewebview2.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[electron.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_DYNAREC_SAFEFLAGS=2
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_INSERT_ARGS=${GPU_ARGS}
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0
BOX64_ENV1=ELECTRON_EXTRA_LAUNCH_ARGS=${GPU_ARGS} --in-process-gpu --no-sandbox

[*electron*]
BOX64_DYNAREC_STRONGMEM=1
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0

[nw.exe]
BOX64_DYNAREC_STRONGMEM=1
BOX64_INPROCESSGPU=1
BOX64_NOSANDBOX=1
BOX64_INSERT_ARGS=${GPU_ARGS}
BOX64_ENV=LIBGL_ALWAYS_SOFTWARE=0
EOF
  echo "box64rc: CEF HW profiles added"
else
  echo "box64rc: CEF HW profiles skip"
fi

python3 - "$launcher" <<'PY'
import sys, re
from pathlib import Path
p = Path(sys.argv[1])
if not p.is_file():
    print("no launcher"); raise SystemExit(0)
t = p.read_text()

# Repair broken patterns from older injects
t2, n = re.subn(
    r'return\s+applyCefHardwareAccelerationEnv\s*\(\s*envVars\s*,\s*guestExecutable\s*\)\s*;\s*'
    r'logCefAndRendererDiagnostics\s*\(\s*envVars\s*,\s*guestExecutable\s*\)\s*;\s*'
    r'final\s+int\s+(\w+)\s*=\s*ProcessHelper\.exec\s*\(',
    r'applyCefHardwareAccelerationEnv(envVars, guestExecutable);\n'
    r'        logCefAndRendererDiagnostics(envVars, guestExecutable);\n'
    r'        return ProcessHelper.exec(',
    t, count=1)
if n:
    t = t2
    print("Launcher: repaired return+void+spawned pattern")

t2, n = re.subn(
    r'final\s+int\s+(\w+)\s*=\s*applyCefHardwareAccelerationEnv\s*\(\s*envVars\s*,\s*guestExecutable\s*\)\s*;\s*'
    r'logCefAndRendererDiagnostics\s*\(\s*envVars\s*,\s*guestExecutable\s*\)\s*;\s*'
    r'(ProcessHelper\.exec\s*\()',
    r'applyCefHardwareAccelerationEnv(envVars, guestExecutable);\n'
    r'        logCefAndRendererDiagnostics(envVars, guestExecutable);\n'
    r'        final int \1 = \2',
    t, count=1)
if n:
    t = t2
    print("Launcher: repaired void-to-int assignment")

t2, n = re.subn(
    r'return\s+applyCefHardwareAccelerationEnv\s*\(\s*envVars\s*,\s*guestExecutable\s*\)\s*;',
    r'applyCefHardwareAccelerationEnv(envVars, guestExecutable);',
    t, count=1)
if n:
    t = t2
    print("Launcher: repaired return-void applyCef")

method = r"""
    private void applyCefHardwareAccelerationEnv(EnvVars envVars, String guestExecutable) {
        if (guestExecutable == null || guestExecutable.isEmpty()) return;
        String g = guestExecutable.toLowerCase(java.util.Locale.US);
        boolean cefLike = g.contains("libcef") || g.contains("chrome") || g.contains("msedge")
                || g.contains("electron") || g.contains("cefsharp") || g.contains("webview2")
                || g.contains("nw.exe") || g.contains("nwjs") || g.contains("cefclient");
        if (!cefLike) return;
        envVars.put("LIBGL_ALWAYS_SOFTWARE", "0");
        envVars.put("BOX64_INPROCESSGPU", "1");
        envVars.put("BOX64_NOSANDBOX", "1");
        String anglePlat = envVars.get("ANGLE_DEFAULT_PLATFORM");
        String useAngle = (anglePlat != null && anglePlat.equalsIgnoreCase("vulkan")) ? "vulkan" : "gl";
        String gpuArgs =
                "--ignore-gpu-blocklist --enable-gpu-rasterization --enable-webgl --enable-webgl2 "
                + "--use-angle=" + useAngle + " "
                + "--enable-features=CanvasOopRasterization,SharedArrayBuffer "
                + "--disable-features=RendererCodeIntegrity "
                + "--disable-gpu-sandbox --disable-seccomp-filter-sandbox";
        if (!envVars.has("BOX64_INSERT_ARGS") || envVars.get("BOX64_INSERT_ARGS").isEmpty()) {
            envVars.put("BOX64_INSERT_ARGS", gpuArgs);
        }
        if (g.contains("electron") && !envVars.has("ELECTRON_EXTRA_LAUNCH_ARGS")) {
            envVars.put("ELECTRON_EXTRA_LAUNCH_ARGS", gpuArgs + " --in-process-gpu --no-sandbox");
        }
        try {
            File cefLogDir = new File(android.os.Environment.getExternalStoragePublicDirectory(
                    android.os.Environment.DIRECTORY_DOCUMENTS), "Winlator/trace");
            if (!cefLogDir.isDirectory()) cefLogDir.mkdirs();
            envVars.put("CHROME_LOG_FILE", new File(cefLogDir, "cef-gpu.log").getPath());
        } catch (Exception e) { /* ignore */ }
        envVars.put("WINLATOR_CEF_HW", "1");
        envVars.put("WINLATOR_CEF_USE_ANGLE", useAngle);
        android.util.Log.i("WinlatorCEF", "HW WebGL path guest=" + guestExecutable + " use-angle=" + useAngle);
    }

    private void logCefAndRendererDiagnostics(EnvVars envVars, String guestExecutable) {
        String line = "DIAG guest=" + guestExecutable
                + " CEF_HW=" + envVars.get("WINLATOR_CEF_HW")
                + " INPROCESSGPU=" + envVars.get("BOX64_INPROCESSGPU")
                + " ANGLE_PLATFORM=" + envVars.get("ANGLE_DEFAULT_PLATFORM")
                + " USE_ANGLE=" + envVars.get("WINLATOR_CEF_USE_ANGLE")
                + " GALLIUM_DRIVER=" + envVars.get("GALLIUM_DRIVER")
                + " LIBGL_ALWAYS_SOFTWARE=" + envVars.get("LIBGL_ALWAYS_SOFTWARE")
                + " GL_FALLBACK=" + envVars.get("WINLATOR_GL_FALLBACK")
                + " GL_FALLBACK_REASON=" + envVars.get("WINLATOR_GL_FALLBACK_REASON");
        android.util.Log.i("WinlatorDiag", line);
        System.err.println("[WinlatorDiag] " + line);
    }
"""

if "private void applyCefHardwareAccelerationEnv" not in t:
    idx = t.rfind("\n}")
    t = t[:idx] + "\n" + method + "\n}\n"

if "applyCefHardwareAccelerationEnv(envVars, guestExecutable)" not in t:
    inject_lines = (
        "applyCefHardwareAccelerationEnv(envVars, guestExecutable);\n"
        "        logCefAndRendererDiagnostics(envVars, guestExecutable);\n"
        "        "
    )
    needles = [
        'String command = rootDir+"/usr/local/bin/box64 "+guestExecutable;',
        'String command = rootDir + "/usr/local/bin/box64 " + guestExecutable;',
    ]
    placed = False
    for needle in needles:
        if needle in t:
            t = t.replace(needle, inject_lines + needle, 1)
            placed = True
            print("Launcher: inject before box64 command")
            break
    if not placed:
        m = re.search(r'^(\s*)return\s+ProcessHelper\.exec\s*\(', t, re.M)
        if m:
            indent = m.group(1)
            t = (
                t[:m.start()]
                + f"{indent}applyCefHardwareAccelerationEnv(envVars, guestExecutable);\n"
                + f"{indent}logCefAndRendererDiagnostics(envVars, guestExecutable);\n"
                + f"{indent}return ProcessHelper.exec("
                + t[m.end():]
            )
            placed = True
            print("Launcher: inject before return ProcessHelper.exec")
    if not placed:
        print("WARN: no inject site found")
else:
    print("Launcher: CEF call site already present")

if re.search(r'return\s+applyCefHardwareAccelerationEnv\s*\(', t):
    raise SystemExit("ERROR: still returning void applyCef")
if re.search(r'=\s*applyCefHardwareAccelerationEnv\s*\(', t):
    raise SystemExit("ERROR: still assigning void applyCef")
p.write_text(t)
print("Launcher: CEF HW OK")
PY

python3 - "$xs" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
if not p.is_file():
    print("no XServer"); raise SystemExit(0)
t = p.read_text()
if "private void logGraphicsBackendSelection" in t:
    print("XServer: backend log already present"); raise SystemExit(0)
method = """
    private void logGraphicsBackendSelection() {
        String vk = graphicsDriver != null && graphicsDriver.length > 0 ? graphicsDriver[0] : "?";
        String gl = graphicsDriver != null && graphicsDriver.length > 1 ? graphicsDriver[1] : "?";
        String dx = dxwrapper != null ? dxwrapper : "?";
        android.util.Log.i("WinlatorDiag", "graphics backend vulkan=" + vk + " opengl=" + gl + " dxwrapper=" + dx);
        System.err.println("[WinlatorDiag] graphics backend vulkan=" + vk + " opengl=" + gl + " dxwrapper=" + dx);
    }
"""
if "resolveOpenGLDriverFallback();" in t:
    t = t.replace(
        "resolveOpenGLDriverFallback();\n                extractGraphicsDriverFiles();",
        "resolveOpenGLDriverFallback();\n                logGraphicsBackendSelection();\n                extractGraphicsDriverFiles();",
        1)
else:
    t = t.replace(
        "extractGraphicsDriverFiles();",
        "logGraphicsBackendSelection();\n                extractGraphicsDriverFiles();",
        1)
if "private void resolveOpenGLDriverFallback() {" in t:
    t = t.replace("    private void resolveOpenGLDriverFallback() {", method + "    private void resolveOpenGLDriverFallback() {", 1)
else:
    t = t.replace("    private void extractGraphicsDriverFiles() {", method + "    private void extractGraphicsDriverFiles() {", 1)
p.write_text(t)
print("XServer: graphics backend diagnostic")
PY

echo "apply-cef-hw-accel: done"
