#!/usr/bin/env bash
# Auto OpenGL fallback: Zink on Turnip when GL is required; Gladio otherwise.
set -euo pipefail
root="${1:?usage: $0 <winlator-root>}"
xs="$root/app/app/src/main/java/com/winlator/XServerDisplayActivity.java"

python3 - "$xs" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if "resolveOpenGLDriverFallback" in t:
    print("OpenGL fallback already present")
    raise SystemExit(0)

method = r'''
    /**
     * When the title needs real OpenGL (WineD3D, weak ANGLE, etc.):
     * prefer Zink (GL\u2192Vulkan) if Turnip is the Vulkan driver, else Gladio.
     */
    private void resolveOpenGLDriverFallback() {
        final String vulkan = graphicsDriver[0];
        String opengl = graphicsDriver[1];
        String reason = null;

        boolean needsDesktopGL = dxwrapper != null && dxwrapper.equals(DXWrappers.WINED3D);
        boolean angleSelected = opengl != null && opengl.equals(GraphicsDrivers.ANGLE);

        if (needsDesktopGL && angleSelected) {
            reason = "WineD3D needs desktop GL (ANGLE is GLES)";
        } else if (angleSelected) {
            try {
                int vk = com.winlator.core.GPUHelper.vkGetApiVersion();
                int major = com.winlator.core.GPUHelper.vkVersionMajor(vk);
                int minor = com.winlator.core.GPUHelper.vkVersionMinor(vk);
                if (major < 1 || (major == 1 && minor < 1)) {
                    reason = "ANGLE needs Vulkan >= 1.1 (have " + major + "." + minor + ")";
                }
            } catch (Throwable e) {
                reason = "ANGLE Vulkan probe failed: " + e.getMessage();
            }
        }

        if (reason == null) return;

        String fallback;
        if (vulkan != null && vulkan.equals(GraphicsDrivers.TURNIP)) {
            fallback = GraphicsDrivers.ZINK;
        } else {
            fallback = GraphicsDrivers.GLADIO;
        }

        android.util.Log.i("WinlatorGL", "OpenGL fallback: " + opengl + " -> " + fallback + " (" + reason + ")");
        graphicsDriver[1] = fallback;
        envVars.put("WINLATOR_GL_FALLBACK", fallback);
        envVars.put("WINLATOR_GL_FALLBACK_REASON", reason);
    }

'''

anchor = "    private void extractGraphicsDriverFiles() {"
if anchor not in t:
    raise SystemExit("extractGraphicsDriverFiles not found")
t = t.replace(anchor, method + "\n" + anchor, 1)

call_anchor = "                extractGraphicsDriverFiles();"
if call_anchor not in t:
    raise SystemExit("extractGraphicsDriverFiles() call not found")
t = t.replace(
    call_anchor,
    "                resolveOpenGLDriverFallback();\n                extractGraphicsDriverFiles();",
    1)

p.write_text(t)
print("OpenGL fallback wired")
PY

echo "apply-opengl-fallback: done"
