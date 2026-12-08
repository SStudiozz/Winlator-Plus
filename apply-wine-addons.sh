#!/usr/bin/env bash
# 1) Bundle Wine Gecko MSI into assets and seed to /usr/share/wine/gecko
# 2) Build vcrun2015 wincomponent from Microsoft VC++ Redistributable (credited)
set -euo pipefail
root="${1:?usage: $0 <winlator-root>}"
java="$root/app/app/src/main/java/com/winlator"
assets="$root/app/app/src/main/assets"
rfi="$java/xenvironment/RootFSInstaller.java"
launcher="$java/xenvironment/components/GuestProgramLauncherComponent.java"
container="$java/container/Container.java"
wc_json="$assets/wincomponents/wincomponents.json"
wc_dir="$assets/wincomponents"
addons_assets="$assets/wine_addons"
mkdir -p "$addons_assets" "$wc_dir"

GECKO_VER=2.47.4
for arch in x86 x86_64; do
  name="wine-gecko-${GECKO_VER}-${arch}.msi"
  out="$addons_assets/$name"
  if [ -s "$out" ]; then echo "gecko asset OK: $name"; continue; fi
  for u in \
    "https://dl.winehq.org/wine/wine-gecko/${GECKO_VER}/$name" \
    "https://github.com/brunodev85/winlator/raw/main/wine_addons/$name"
  do
    echo "GET $u"
    if curl -fL --retry 3 --retry-delay 2 -o "$out.part" "$u"; then
      mv "$out.part" "$out"
      echo "saved $out"
      break
    fi
    rm -f "$out.part"
  done
  [ -s "$out" ] || echo "WARN: missing $name"
done

if [ -f "$rfi" ]; then
python3 - "$rfi" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if "ensureWineGeckoAddons" in t:
    print("RootFSInstaller: gecko seed already present")
    sys.exit(0)
helper = r'''
    private static void ensureWineGeckoAddons(Context context, File rootDir) {
        File geckoDir = new File(rootDir, "usr/share/wine/gecko");
        if (!geckoDir.isDirectory() && !geckoDir.mkdirs()) return;
        String[] names = new String[] {
            "wine-gecko-2.47.4-x86.msi",
            "wine-gecko-2.47.4-x86_64.msi"
        };
        for (String name : names) {
            File dest = new File(geckoDir, name);
            if (dest.isFile() && dest.length() > 1024L) continue;
            try (java.io.InputStream in = context.getAssets().open("wine_addons/" + name);
                 java.io.FileOutputStream out = new java.io.FileOutputStream(dest)) {
                byte[] buf = new byte[65536];
                int n;
                while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
                android.util.Log.i("RootFSInstaller", "Seeded Wine Gecko: " + dest.getAbsolutePath());
            } catch (Exception e) {
                android.util.Log.w("RootFSInstaller", "Gecko seed " + name + ": " + e.getMessage());
            }
        }
    }
'''
idx = t.rfind("\n}")
t = t[:idx] + "\n" + helper + "\n}\n"
old = """            if (success) {
                rootFS.createRFSVersionFile(LATEST_VERSION);
                resetContainerRFSVersions(activity);
            }"""
new = """            if (success) {
                ensureWineGeckoAddons(activity, rootDir);
                rootFS.createRFSVersionFile(LATEST_VERSION);
                resetContainerRFSVersions(activity);
            }"""
if old not in t:
    raise SystemExit("RootFSInstaller: success block not found")
t = t.replace(old, new, 1)
p.write_text(t)
print("RootFSInstaller: ensureWineGeckoAddons hooked")
PY
fi

if [ -f "$launcher" ]; then
python3 - "$launcher" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text()
if "ensureWineGeckoOnRootFS" in t:
    print("Launcher: gecko ensure already present")
    sys.exit(0)
method = r'''
    private void ensureWineGeckoOnRootFS() {
        try {
            File rootDir = environment.getRootFS().getRootDir();
            File geckoDir = new File(rootDir, "usr/share/wine/gecko");
            if (!geckoDir.isDirectory()) geckoDir.mkdirs();
            Context context = environment.getContext();
            for (String name : new String[] {
                    "wine-gecko-2.47.4-x86.msi", "wine-gecko-2.47.4-x86_64.msi"}) {
                File dest = new File(geckoDir, name);
                if (dest.isFile() && dest.length() > 1024L) continue;
                try (java.io.InputStream in = context.getAssets().open("wine_addons/" + name);
                     java.io.FileOutputStream out = new java.io.FileOutputStream(dest)) {
                    byte[] buf = new byte[65536];
                    int n;
                    while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
                    Log.i(TAG, "Seeded Wine Gecko: " + dest.getPath());
                } catch (Exception e) {
                    Log.w(TAG, "Gecko seed " + name + ": " + e.getMessage());
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "ensureWineGeckoOnRootFS: " + e.getMessage());
        }
    }
'''
idx = t.rfind("\n}")
t = t[:idx] + "\n" + method + "\n}\n"
if "extractBox64File();" in t:
    t = t.replace("extractBox64File();", "extractBox64File();\n            ensureWineGeckoOnRootFS();", 1)
p.write_text(t)
print("Launcher: ensureWineGeckoOnRootFS on start")
PY
fi

build_vcrun2015() {
  local work=/tmp/vcrun2015-build
  rm -rf "$work"
  mkdir -p "$work/system32" "$work/syswow64" "$work/dl" "$work/x86" "$work/x64"
  echo "Downloading Microsoft Visual C++ 2015-2022 Redistributable..."
  curl -fL --retry 3 -o "$work/dl/vc_redist.x86.exe" "https://aka.ms/vs/17/release/vc_redist.x86.exe"
  curl -fL --retry 3 -o "$work/dl/vc_redist.x64.exe" "https://aka.ms/vs/17/release/vc_redist.x64.exe"
  command -v cabextract >/dev/null || (apt-get update -qq && apt-get install -y -qq cabextract)
  command -v zstd >/dev/null || (apt-get update -qq && apt-get install -y -qq zstd)
  cabextract -d "$work/x86" "$work/dl/vc_redist.x86.exe" >/dev/null 2>&1 || true
  cabextract -d "$work/x64" "$work/dl/vc_redist.x64.exe" >/dev/null 2>&1 || true
  find "$work/x86" -type f | while read -r f; do
    case "$f" in *.cab|*a1[0-9]) cabextract -d "$work/x86/out" "$f" >/dev/null 2>&1 || true ;; esac
  done
  find "$work/x64" -type f | while read -r f; do
    case "$f" in *.cab|*a1[0-9]) cabextract -d "$work/x64/out" "$f" >/dev/null 2>&1 || true ;; esac
  done
  pick() {
    local dest="$1" name="$2" prefer="$3" f
    f=$(find "$prefer" "$work" -iname "$name" 2>/dev/null | head -1 || true)
    if [ -n "$f" ]; then cp -f "$f" "$dest/$name"; echo "  $dest/$name"; fi
  }
  for d in msvcp140.dll vcruntime140.dll concrt140.dll vcomp140.dll mfc140.dll mfc140u.dll; do
    pick "$work/syswow64" "$d" "$work/x86"
  done
  for d in msvcp140.dll vcruntime140.dll vcruntime140_1.dll concrt140.dll vcomp140.dll mfc140.dll mfc140u.dll msvcp140_1.dll; do
    pick "$work/system32" "$d" "$work/x64"
  done
  local n; n=$(find "$work/system32" "$work/syswow64" -name '*.dll' 2>/dev/null | wc -l)
  echo "vcrun2015 DLL count: $n"
  [ "$n" -ge 4 ] || return 1
  (cd "$work" && tar -cf - system32 syswow64 | zstd -T0 -18 -o "$wc_dir/vcrun2015.tzst")
  cat > "$wc_dir/vcrun2015.CREDIT.txt" << 'EOF'
vcrun2015 Winlator component
Source: Microsoft Visual C++ 2015-2022 Redistributable (x86 and x64)
  https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist
  https://aka.ms/vs/17/release/vc_redist.x86.exe
  https://aka.ms/vs/17/release/vc_redist.x64.exe
Copyright (c) Microsoft Corporation.
Redistributed under the Microsoft Visual C++ Redistributable license
for Windows application compatibility under Wine/Winlator.
EOF
  ls -la "$wc_dir/vcrun2015.tzst"
}

if [ ! -s "$wc_dir/vcrun2015.tzst" ]; then
  build_vcrun2015 || echo "WARN: vcrun2015 packaging failed"
fi

if [ -f "$wc_json" ]; then
python3 - "$wc_json" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1])
data=json.loads(p.read_text())
data["vcrun2015"]={
  "dlnames": ["msvcp140","vcruntime140","vcruntime140_1","concrt140","vcomp140","mfc140","mfc140u","mfcm140","mfcm140u","msvcp140_1"],
  "restoreBuiltinDlls": False,
  "credit": "Microsoft Visual C++ 2015-2022 Redistributable"
}
p.write_text(json.dumps(data, indent=4)+"\n")
print("wincomponents.json: vcrun2015 registered")
PY
fi

if [ -f "$container" ]; then
python3 - "$container" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1])
t=p.read_text()
if "vcrun2015=1" in t:
    print("Container: vcrun2015 already default on")
elif "vcrun2010=1" in t:
    t=t.replace("vcrun2010=1","vcrun2010=1,vcrun2015=1",1)
    t=t.replace("vcrun2010=0,wmdecoder=0","vcrun2010=0,vcrun2015=0,wmdecoder=0",1)
    p.write_text(t)
    print("Container: DEFAULT_WINCOMPONENTS includes vcrun2015=1")
else:
    print("WARN: unexpected DEFAULT_WINCOMPONENTS")
PY
fi

echo "apply-wine-addons: done"
