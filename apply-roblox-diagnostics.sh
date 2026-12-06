#!/usr/bin/env bash
set -euo pipefail

src_root="${1:?source root required}"
launcher="$src_root/app/app/src/main/java/com/winlator/xenvironment/components/GuestProgramLauncherComponent.java"
activity="$src_root/app/app/src/main/java/com/winlator/XServerDisplayActivity.java"

python3 - "$launcher" "$activity" <<'PY'
from pathlib import Path
import sys

launcher = Path(sys.argv[1])
activity = Path(sys.argv[2])

p = launcher.read_text()
if 'private static final String TAG = "GuestProgramLauncher";' not in p:
    p = p.replace('import android.os.Process;\n', 'import android.os.Process;\nimport android.util.Log;\n', 1)
    p = p.replace('public class GuestProgramLauncherComponent extends EnvironmentComponent {\n', 'public class GuestProgramLauncherComponent extends EnvironmentComponent {\n    private static final String TAG = "GuestProgramLauncher";\n', 1)
    needle = '''        String command = rootDir+"/usr/local/bin/box64";
        if (!box64LaunchFlags.isEmpty()) command += " "+box64LaunchFlags;
        command += " "+guestExecutable;

        return ProcessHelper.exec(command, envVars, rootDir, (status) -> {'''
    replacement = '''        String command = rootDir+"/usr/local/bin/box64";
        if (!box64LaunchFlags.isEmpty()) command += " "+box64LaunchFlags;
        command += " "+guestExecutable;

        logLaunchProvenance(rootFS, envVars, command);

        return ProcessHelper.exec(command, envVars, rootDir, (status) -> {'''
    if needle not in p:
        raise SystemExit('launcher command insertion point not found')
    p = p.replace(needle, replacement, 1)
    needle = '''    private void extractBox64File() {
'''
    replacement = '''    /**
     * Diagnostic-only runtime provenance. This does not reject a runtime or
     * change existing defaults; it records which Wine/Box64 tree was actually
     * selected before correlating any loader warning with that tree.
     */
    private void logLaunchProvenance(RootFS rootFS, EnvVars launchEnv, String command) {
        File rootDir = rootFS.getRootDir();
        File wineDir = new File(rootDir, rootFS.getWinePath());
        File wineLoader = new File(wineDir, "bin/wine");
        File netapiUnix = new File(wineDir, "lib/wine/x86_64-unix/netapi32.so");
        File netapiPe = new File(wineDir, "lib/wine/x86_64-windows/netapi32.dll");
        Log.d(TAG, "Launch provenance: box64="+new File(rootDir, "/usr/local/bin/box64").getPath()
            +", wineRoot="+wineDir.getPath()
            +", wineLoader="+wineLoader.getPath()+" exists="+wineLoader.isFile()
            +", wineVersion="+DefaultVersion.WINED3D
            +", box64Version="+DefaultVersion.BOX64);
        Log.d(TAG, "Launch provenance: prefix="+launchEnv.get("WINEPREFIX")
            +", home="+launchEnv.get("HOME")
            +", user="+launchEnv.get("USER")
            +", path="+launchEnv.get("PATH"));
        Log.d(TAG, "Launch provenance: netapi32.so="+netapiUnix.getPath()
            +" exists="+netapiUnix.isFile()+" bytes="+(netapiUnix.isFile() ? netapiUnix.length() : 0)
            +", netapi32.dll="+netapiPe.getPath()
            +" exists="+netapiPe.isFile()+" bytes="+(netapiPe.isFile() ? netapiPe.length() : 0));
        Log.d(TAG, "Launch provenance: command="+command);
    }

    private void extractBox64File() {
'''
    if needle not in p:
        raise SystemExit('launcher method insertion point not found')
    p = p.replace(needle, replacement, 1)
    launcher.write_text(p)

p = activity.read_text()
if 'private static final String TAG = "XServerDisplayActivity";' not in p:
    p = p.replace('import android.os.Bundle;\n', 'import android.os.Bundle;\nimport android.util.Log;\n', 1)
    p = p.replace('public class XServerDisplayActivity extends AppCompatActivity implements NavigationView.OnNavigationItemSelectedListener {\n', 'public class XServerDisplayActivity extends AppCompatActivity implements NavigationView.OnNavigationItemSelectedListener {\n    private static final String TAG = "XServerDisplayActivity";\n', 1)
    needle = '''            String desktopName = shortcut != null || getIntent().hasExtra("exec_path") ? "nogui" : "shell";
            String guestExecutable = "wine explorer /desktop="+desktopName+","+xServer.screenInfo+" "+getWineStartCommand();
            guestProgramLauncherComponent.setGuestExecutable(guestExecutable);'''
    replacement = '''            String desktopName = shortcut != null || getIntent().hasExtra("exec_path") ? "nogui" : "shell";
            String wineStartCommand = getWineStartCommand();
            String guestExecutable = "wine explorer /desktop="+desktopName+","+xServer.screenInfo+" "+wineStartCommand;
            Log.d(TAG, "Guest launch provenance: container="+container.id
                +", wineVersion="+container.getWineVersion()
                +", rootfs="+rootFS.getRootDir().getPath()
                +", winePath="+rootFS.getWinePath()
                +", shortcutPath="+(shortcut != null ? shortcut.path : "<none>")
                +", execPathExtra="+getIntent().getStringExtra("exec_path")
                +", wineCommand="+wineStartCommand);
            guestProgramLauncherComponent.setGuestExecutable(guestExecutable);'''
    if needle not in p:
        raise SystemExit('activity launch insertion point not found')
    p = p.replace(needle, replacement, 1)
    activity.write_text(p)
PY
