#!/usr/bin/env bash
set -euo pipefail
src_root="${1:?source root required}"
launcher="$src_root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
activity="$src_root/app/app/src/main/java/com/winlator/XServerDisplayActivity.java"
python3 - "$launcher" "$activity" <<'PY'
from pathlib import Path
import sys
launcher, activity = map(Path, sys.argv[1:])
p = launcher.read_text()
if 'Launch provenance:' not in p:
    p = p.replace('import android.os.Process;\n', 'import android.os.Process;\nimport android.util.Log;\n', 1)
    p = p.replace('public class GuestProgramLauncherComponent extends EnvironmentComponent {\n', 'public class GuestProgramLauncherComponent extends EnvironmentComponent {\n    private static final String TAG = "GuestProgramLauncher";\n', 1)
    old = '        String command = rootDir+"/usr/local/bin/box64 "+guestExecutable;\n\n        return ProcessHelper.exec(command, envVars, rootDir, (status) -> {'
    new = '        String command = rootDir+"/usr/local/bin/box64 "+guestExecutable;\n        logLaunchProvenance(rootFS, envVars, command);\n\n        return ProcessHelper.exec(command, envVars, rootDir, (status) -> {'
    if old not in p: raise SystemExit('upstream launcher command insertion point not found')
    p = p.replace(old, new, 1)
    marker = '    private void extractBox64File() {\n'
    method = '''    private void logLaunchProvenance(RootFS rootFS, EnvVars launchEnv, String command) {
        File rootDir = rootFS.getRootDir();
        File wineDir = new File(rootDir, rootFS.getWinePath());
        File wineLoader = new File(wineDir, "bin/wine");
        File netapiUnix = new File(wineDir, "lib/wine/x86_64-unix/netapi32.so");
        File netapiPe = new File(wineDir, "lib/wine/x86_64-windows/netapi32.dll");
        Log.d(TAG, "Launch provenance: box64="+new File(rootDir, "/usr/local/bin/box64").getPath()
            +", wineLoader="+wineLoader.getPath()+" exists="+wineLoader.isFile()
            +", wineVersion="+DefaultVersion.WINED3D+", box64Version="+DefaultVersion.BOX64);
        Log.d(TAG, "Launch provenance: prefix="+launchEnv.get("WINEPREFIX")+", home="+launchEnv.get("HOME")+", path="+launchEnv.get("PATH"));
        Log.d(TAG, "Launch provenance: netapi32.so="+netapiUnix.getPath()+" exists="+netapiUnix.isFile()+" bytes="+(netapiUnix.isFile() ? netapiUnix.length() : 0)
            +", netapi32.dll="+netapiPe.getPath()+" exists="+netapiPe.isFile()+" bytes="+(netapiPe.isFile() ? netapiPe.length() : 0));
        Log.d(TAG, "Launch provenance: command="+command);
    }

'''
    if marker not in p: raise SystemExit('launcher extraction marker not found')
    p = p.replace(marker, method + marker, 1)
    launcher.write_text(p)
p = activity.read_text()
if 'Guest launch provenance:' not in p:
    old = '            String guestExecutable = "wine explorer /desktop="+desktopName+","+xServer.screenInfo+" "+getWineStartCommand();\n            guestProgramLauncherComponent.setGuestExecutable(guestExecutable);'
    new = '            String wineStartCommand = getWineStartCommand();\n            String guestExecutable = "wine explorer /desktop="+desktopName+","+xServer.screenInfo+" "+wineStartCommand;\n            android.util.Log.d("XServerDisplayActivity", "Guest launch provenance: container="+container.id+", wineVersion="+container.getWineVersion()+", wineCommand="+wineStartCommand);\n            guestProgramLauncherComponent.setGuestExecutable(guestExecutable);'
    if old not in p: raise SystemExit('upstream activity launch insertion point not found')
    activity.write_text(p.replace(old, new, 1))
PY
chmod +x "$0"
