#!/usr/bin/env bash
# Integrate Google ANGLE (Vulkan backend) as OpenGL renderer "ANGLE Vulkan".
set -euo pipefail

# Resolve absolute paths FIRST (critical: later cd must not break relative targets)
root="$(cd "${1:?usage: $0 <winlator-root>}" && pwd)"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
java="$root/app/app/src/main/java/com/winlator"
gd="$java/container/GraphicsDrivers.java"
dv="$java/core/DefaultVersion.java"
xs="$java/XServerDisplayActivity.java"
assets_gd="$root/app/app/src/main/assets/graphics_driver"
mkdir -p "$assets_gd"
assets_gd="$(cd "$assets_gd" && pwd)"

ANGLE_VER=2.1
ANGLE_ASSET="$assets_gd/angle-${ANGLE_VER}.tzst"

if [ -s "$ANGLE_ASSET" ]; then
  echo "ANGLE asset present: $ANGLE_ASSET ($(wc -c <"$ANGLE_ASSET") bytes)"
elif [ -s "$script_dir/patches/angle-${ANGLE_VER}.tzst" ]; then
  cp -a "$script_dir/patches/angle-${ANGLE_VER}.tzst" "$ANGLE_ASSET"
  echo "Installed ANGLE from patches/ -> $ANGLE_ASSET"
else
  echo "Building ANGLE package from angle-android minimal deb..."
  work="/tmp/angle-winlator-build-$$"
  rm -rf "$work"
  mkdir -p "$work/ex" "$work/pkg/usr/lib/angle" "$work/pkg/usr/share/angle"
  deb="/tmp/angle-android-min.deb"
  if [ ! -s "$deb" ]; then
    curl -fL --retry 3 -o "$deb" \
      "https://github.com/ar37-rs/virgl-angle/releases/download/latest/angle-android_2.1.24570_minimal.deb"
  fi
  (
    cd "$work/ex"
    ar x "$deb"
    tar -xf data.tar.xz
  )
  src="$work/ex/data/data/com.termux/files/usr/opt/angle-android/vulkan"
  if [ ! -d "$src" ]; then
    echo "ERROR: ANGLE vulkan libs not found under $src"
    find "$work/ex" -name 'libEGL*.so' 2>/dev/null | head
    exit 1
  fi
  cp -a "$src"/*.so "$work/pkg/usr/lib/angle/"
  (
    cd "$work/pkg/usr/lib/angle"
    ln -sf libEGL_angle.so libEGL.so
    ln -sf libEGL_angle.so libEGL.so.1
    ln -sf libGLESv2_angle.so libGLESv2.so
    ln -sf libGLESv2_angle.so libGLESv2.so.2
    ln -sf libGLESv1_CM_angle.so libGLESv1_CM.so
    ln -sf libGLESv1_CM_angle.so libGLESv1_CM.so.1
  )
  echo 'Google ANGLE Vulkan backend for Winlator-Plus' > "$work/pkg/usr/share/angle/README.txt"
  command -v zstd >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y -qq zstd; }
  # Write to absolute temp path then copy (never relative after cd)
  tmp_out="$work/angle-${ANGLE_VER}.tzst"
  (cd "$work/pkg" && tar -cf - usr | zstd -T0 -18 -o "$tmp_out")
  test -s "$tmp_out"
  cp -a "$tmp_out" "$ANGLE_ASSET"
  test -s "$ANGLE_ASSET"
  echo "Wrote $ANGLE_ASSET ($(wc -c <"$ANGLE_ASSET") bytes)"
  rm -rf "$work"
fi

python3 - "$gd" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if 'ANGLE = "angle"' in t:
    print("GraphicsDrivers: ANGLE already present"); raise SystemExit(0)
t = t.replace(
    'public static final String GLADIO = "gladio";',
    'public static final String GLADIO = "gladio";\n    public static final String ANGLE = "angle";', 1)
t = t.replace(
    'case GLADIO: return "Gladio";\n            default: return "None";',
    'case GLADIO: return "Gladio";\n            case ANGLE: return "ANGLE Vulkan";\n            default: return "None";', 1)
t = t.replace(
    'return identifier != null && (identifier.equals(ZINK) || identifier.equals(VIRGL) || identifier.equals(GLADIO));',
    'return identifier != null && (identifier.equals(ZINK) || identifier.equals(VIRGL) || identifier.equals(GLADIO) || identifier.equals(ANGLE));', 1)
t = t.replace(
    'return new String[]{getName(ZINK), getName(VIRGL), getName(GLADIO)};',
    'return new String[]{getName(ZINK), getName(VIRGL), getName(GLADIO), getName(ANGLE)};', 1)
p.write_text(t)
print("GraphicsDrivers: ANGLE Vulkan registered")
PY

python3 - "$dv" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if 'public static final String ANGLE' in t:
    print("DefaultVersion: ANGLE already present"); raise SystemExit(0)
t = t.replace(
    'public static final String GLADIO = "1.0";',
    'public static final String GLADIO = "1.0";\n    public static final String ANGLE = "2.1";', 1)
t = t.replace(
    'case "GLADIO": return GLADIO;',
    'case "GLADIO": return GLADIO;\n            case "ANGLE": return ANGLE;', 1)
p.write_text(t)
print("DefaultVersion.ANGLE = 2.1")
PY

python3 - "$xs" <<'PY'
import sys, re
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if "ANGLE_DEFAULT_PLATFORM" in t:
    print("XServerDisplayActivity: ANGLE already present"); raise SystemExit(0)

angle_case = r'''            case GraphicsDrivers.ANGLE: {
                envVars.put("ANGLE_DEFAULT_PLATFORM", "vulkan");
                envVars.put("ANGLE_FORCE_VULKAN_VALIDATION", "0");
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
                            "Vulkan API " + major + "." + minor + " < 1.1");
                        envVars.put("ANGLE_FEATURE_OVERRIDES_DISABLED",
                            "SupportsDepthClipControl,SupportsPrimitiveTopologyListRestart");
                    } else {
                        android.util.Log.i("WinlatorANGLE", "Vulkan API " + major + "." + minor + " OK for ANGLE");
                    }
                } catch (Throwable e) {
                    android.util.Log.w("WinlatorANGLE", "vkGetApiVersion: " + e.getMessage());
                }
                envVars.remove("GALLIUM_DRIVER");
                if (changed) {
                    TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, this,
                        "graphics_driver/angle-"+DefaultVersion.ANGLE+".tzst", rootDir);
                }
                break;
            }
'''

m = re.search(r'(case GraphicsDrivers\.GLADIO:\s*.*?break;\s*)', t, re.S)
if m:
    t = t[:m.end()] + "\n" + angle_case + t[m.end():]
else:
    idx = t.find('case GraphicsDrivers.GLADIO:')
    if idx < 0:
        raise SystemExit('GLADIO case not found')
    br = t.find('break;', t.find('gladio-', idx))
    br_end = br + len('break;')
    t = t[:br_end] + "\n" + angle_case + t[br_end:]

old_del = 'FileUtils.delete(new File(libDir, "libGL.so.1.7.0"));'
if old_del in t:
    t = t.replace(old_del, old_del + '\n            FileUtils.delete(new File(rootDir, "usr/lib/angle"));', 1)

p.write_text(t)
print("XServerDisplayActivity: ANGLE Vulkan activation wired")
assert "ANGLE_DEFAULT_PLATFORM" in p.read_text()
PY

echo "apply-angle-vulkan: done ($ANGLE_ASSET)"
