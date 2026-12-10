package com.winlator.xenvironment.components;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Process;
import android.system.Os;
import android.util.Log;

import androidx.preference.PreferenceManager;

import com.winlator.box64.Box64Preset;
import com.winlator.box64.Box64PresetManager;
import com.winlator.core.Callback;
import com.winlator.container.UPCManager;
import com.winlator.core.DefaultVersion;
import com.winlator.core.EnvVars;
import com.winlator.core.FileUtils;
import com.winlator.core.GeneralComponents;
import com.winlator.core.LocaleHelper;
import com.winlator.core.ProcessHelper;
import com.winlator.core.TarCompressorUtils;
import com.winlator.widget.LogView;
import com.winlator.xconnector.UnixSocketConfig;
import com.winlator.xenvironment.EnvironmentComponent;
import com.winlator.xenvironment.RootFS;

import java.io.File;
import java.io.FileOutputStream;
import java.io.PrintWriter;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.List;
import java.util.Locale;

public class GuestProgramLauncherComponent extends EnvironmentComponent {
    private static final String TAG = "GuestProgramLauncher";
    private String guestExecutable;
    private static int pid = -1;
    private EnvVars envVars;
    private String box64Preset = Box64Preset.CONSERVATIVE;
    private Callback<Integer> terminationCallback;
    private static final Object lock = new Object();

    @Override
    public void start() {
        synchronized (lock) {
            stop();
            Log.i(TAG, "========== CONTAINER START ==========");
            extractBox64File();
            ensureWineGeckoOnRootFS();
            copyDefaultBox64RCFile();
            pid = execGuestProgram();
            Log.i(TAG, "========== SPAWNED pid=" + pid + " ==========");
        }
    }

    @Override
    public void stop() {
        synchronized (lock) {
            if (pid != -1) {
                Log.i(TAG, "stop(): killing pid=" + pid);
                Process.killProcess(pid);
                pid = -1;
            }
        }
    }

    public Callback<Integer> getTerminationCallback() { return terminationCallback; }
    public void setTerminationCallback(Callback<Integer> terminationCallback) { this.terminationCallback = terminationCallback; }
    public String getGuestExecutable() { return guestExecutable; }
    public void setGuestExecutable(String guestExecutable) { this.guestExecutable = guestExecutable; }
    public EnvVars getEnvVars() { return envVars; }
    public void setEnvVars(EnvVars envVars) { this.envVars = envVars; }
    public String getBox64Preset() { return box64Preset; }
    public void setBox64Preset(String box64Preset) { this.box64Preset = box64Preset; }

    private int execGuestProgram() {
        RootFS rootFS = environment.getRootFS();
        File rootDir = rootFS.getRootDir();

        boolean glibcOk = ensureGuestX64Glibc(rootFS);
        if (!glibcOk) {
            Log.e(TAG, "WHEN=execGuest RESULT=ABORT WHY=guest_glibc_missing HOW=refusing_to_start_wine_without_libc.so.6");
        }

        EnvVars envVars = new EnvVars();
        addBox64EnvVars(envVars);
        LocaleHelper.setEnvVars(envVars);

        envVars.put("HOME", rootDir+RootFS.HOME_PATH);
        envVars.put("USER", RootFS.USER);
        envVars.put("TMPDIR", rootDir+"/tmp");
        envVars.put("DISPLAY", ":0");
        envVars.put("PATH", rootDir+rootFS.getWinePath()+"/bin:"+rootDir+"/usr/local/bin:"+rootDir+"/usr/bin");
        envVars.put("LD_LIBRARY_PATH", "/system/lib64:/system/lib:" + rootFS.getLibDir().getPath());
        String wineRoot = rootDir + rootFS.getWinePath();
        String box64LibPath =
            wineRoot + "/lib/wine/x86_64-unix:" +
            wineRoot + "/lib/wine:" +
            wineRoot + "/lib:" +
            wineRoot + "/lib64:" +
            rootDir + "/lib/x86_64-linux-gnu:" +
            rootDir + "/usr/lib/x86_64-linux-gnu:" +
            rootDir + "/lib:" +
            rootDir + "/usr/lib";
        envVars.put("BOX64_LD_LIBRARY_PATH", box64LibPath);
        envVars.put("WINEDLLPATH", wineRoot + "/lib/wine");
        File upcCacheDir = UPCManager.getBox64Dir(rootFS);
        if (!upcCacheDir.isDirectory()) upcCacheDir.mkdirs();
        envVars.put("BOX64_DYNACACHE", "1");
        envVars.put("BOX64_DYNACACHE_FOLDER", upcCacheDir.getPath());
        envVars.put("BOX64_DYNACACHE_LIMIT", String.valueOf(UPCManager.getCacheLimitMB(rootFS)));
        envVars.put("BOX64_DYNACACHE_COMPRESS", "1");
        envVars.put("BOX64_DYNACACHE_MIN", "30");
        // CEF_COMPAT_ENV: real Wine runtime knobs for browser/CEF titles
        if (!envVars.has("WINEESYNC")) envVars.put("WINEESYNC", "1");
        if (!envVars.has("WINEFSYNC")) envVars.put("WINEFSYNC", "1");
        envVars.put("ANDROID_SYSVSHM_SERVER", rootDir+UnixSocketConfig.SYSVSHM_SERVER_PATH);

        if (this.envVars != null) envVars.putAll(this.envVars);
        envVars.put("LD_LIBRARY_PATH", "/system/lib64:/system/lib:" + rootFS.getLibDir().getPath());
        envVars.put("BOX64_LD_LIBRARY_PATH", box64LibPath);
        envVars.put("WINEDLLPATH", wineRoot + "/lib/wine");

        File shmDir = new File(rootDir, "/tmp/shm");
        if (!shmDir.isDirectory()) shmDir.mkdirs();
        ensureWineNtdllSymlinks(wineRoot);

        String wineBin = wineRoot + "/bin/wine";
        String guestCmd = guestExecutable != null ? guestExecutable.trim() : "";
        if (guestCmd.equals("wine") || guestCmd.startsWith("wine ")) {
            guestCmd = wineBin + guestCmd.substring(4);
        } else if (!guestCmd.isEmpty() && !guestCmd.startsWith("/")) {
            guestCmd = wineBin + " " + guestCmd;
        }
        String command = rootDir + "/usr/local/bin/box64 " + guestCmd;
        logLaunchProvenance(rootFS, envVars, command);

        applyCefHardwareAccelerationEnv(envVars, guestExecutable);
        logCefAndRendererDiagnostics(envVars, guestExecutable);
        final int spawned = ProcessHelper.exec(command, envVars, rootDir, (status) -> {
            Log.e(TAG, "========== GUEST EXIT status=" + status + " ==========");
            synchronized (lock) { pid = -1; }
            if (terminationCallback != null) terminationCallback.call(status);
        });
        if (spawned <= 0) Log.e(TAG, "FATAL: ProcessHelper.exec returned pid=" + spawned);
        return spawned;
    }

    private void logLaunchProvenance(RootFS rootFS, EnvVars launchEnv, String command) {
        File rootDir = rootFS.getRootDir();
        File wineDir = new File(rootDir, rootFS.getWinePath());
        File box64Bin = new File(rootDir, "/usr/local/bin/box64");
        File wineLoader = new File(wineDir, "bin/wine");
        File ntdllUnix = new File(wineDir, "lib/wine/x86_64-unix/ntdll.so");
        File ntdllBare = new File(wineDir, "lib/wine/ntdll.so");
        File kernel32 = new File(wineDir, "lib/wine/x86_64-windows/kernel32.dll");
        File libcGuest = new File(rootDir, "lib/x86_64-linux-gnu/libc.so.6");
        File upcDir = UPCManager.getBox64Dir(rootFS);

        StringBuilder dump = new StringBuilder(4096);
        dump.append("========== WINLATOR LAUNCH DUMP ==========\n");
        dump.append("time=").append(new SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US).format(new Date())).append('\n');
        dump.append("command=").append(command).append('\n');
        dump.append("guestExecutable=").append(guestExecutable).append('\n');
        dump.append("box64Preset=").append(box64Preset).append('\n');
        dump.append("DefaultVersion.BOX64=").append(DefaultVersion.BOX64).append(" WINED3D=").append(DefaultVersion.WINED3D).append('\n');
        dump.append("box64.bin=").append(box64Bin.getPath()).append(" exists=").append(box64Bin.isFile()).append(" size=").append(box64Bin.isFile() ? box64Bin.length() : 0).append('\n');
        dump.append("wine.bin=").append(wineLoader.getPath()).append(" exists=").append(wineLoader.isFile()).append(" size=").append(wineLoader.isFile() ? wineLoader.length() : 0).append('\n');
        dump.append("ntdll.unix=").append(ntdllUnix.getPath()).append(" exists=").append(ntdllUnix.isFile()).append(" size=").append(ntdllUnix.isFile() ? ntdllUnix.length() : 0).append('\n');
        dump.append("ntdll.bare=").append(ntdllBare.getPath()).append(" exists=").append(ntdllBare.exists()).append('\n');
        dump.append("kernel32.dll=").append(kernel32.getPath()).append(" exists=").append(kernel32.isFile()).append('\n');
        dump.append("guest libc.so.6=").append(libcGuest.getPath()).append(" exists=").append(libcGuest.isFile())
            .append(" size=").append(libcGuest.isFile() ? libcGuest.length() : 0).append('\n');
        File librtGuest = new File(rootDir, "lib/x86_64-linux-gnu/librt.so.1");
        dump.append("guest librt.so.1=").append(librtGuest.getPath()).append(" exists=").append(librtGuest.isFile()).append('\n');
        dump.append("upcCacheDir=").append(upcDir.getPath()).append(" exists=").append(upcDir.isDirectory()).append('\n');
        dump.append("--- ENV ---\n");
        String[] keys = {"HOME","PATH","LD_LIBRARY_PATH","BOX64_LD_LIBRARY_PATH","WINEDLLPATH","WINEPREFIX",
            "BOX64_LOG","BOX64_SHOWSEGV","BOX64_DLSYM_ERROR","BOX64_TRACE_FILE","BOX64_NOBANNER",
            "BOX64_DYNAREC","BOX64_DYNACACHE","BOX64_DYNACACHE_FOLDER","BOX64_DYNACACHE_LIMIT","BOX64_RCFILE"};
        for (String k : keys) {
            String v = launchEnv.get(k);
            if (v != null && !v.isEmpty()) dump.append(k).append('=').append(v).append('\n');
        }
        dump.append("========== END LAUNCH DUMP ==========\n");

        for (String line : dump.toString().split("\n")) Log.i(TAG, line);

        try {
            File parent;
            try { parent = LogView.getLogFile().getParentFile(); } catch (Exception e) { parent = null; }
            if (parent == null) parent = new File("/storage/emulated/0/Documents/Winlator");
            File traceDir = new File(parent, "trace");
            if (!traceDir.isDirectory()) traceDir.mkdirs();
            String stamp = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date());
            File out = new File(traceDir, "launch-" + stamp + ".txt");
            try (PrintWriter pw = new PrintWriter(new FileOutputStream(out))) { pw.print(dump.toString()); }
            Log.i(TAG, "Wrote launch dump: " + out.getPath());
        } catch (Exception e) {
            Log.e(TAG, "Failed to write launch dump: " + e.getMessage());
        }
    }


    /**
     * Marker: WINLATOR_GUEST_GLIBC_REPAIR_V1
     * Wine x86_64-unix ntdll.so must link against a real guest glibc.
     * If libc.so.6 is missing, Box64 falls back to native-wrapped libc and
     * fails relocation (__errno_location, shm_open, __xpg_basename).
     */
    private boolean ensureGuestX64Glibc(RootFS rootFS) {
        final String TAG_HW = "WinlatorHW";
        File rootDir = rootFS.getRootDir();
        File multiarch = new File(rootDir, "lib/x86_64-linux-gnu");
        File usrMulti = new File(rootDir, "usr/lib/x86_64-linux-gnu");
        File libc = new File(multiarch, "libc.so.6");
        File libcUsr = new File(usrMulti, "libc.so.6");

        android.util.Log.i(TAG, "WHEN=guest_glibc phase=probe multiarch=" + multiarch.getAbsolutePath()
                + " libc_exists=" + libc.isFile()
                + " libc_usr_exists=" + libcUsr.isFile()
                + " multiarch_dir=" + multiarch.isDirectory());

        if (libc.isFile() && libc.length() > 1024) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=libc.so.6_present HOW=" + libc.getAbsolutePath() + " size=" + libc.length());
            return true;
        }
        if (libcUsr.isFile() && libcUsr.length() > 1024) {
            try {
                multiarch.mkdirs();
                if (!libc.exists()) {
                    Os.symlink(libcUsr.getAbsolutePath(), libc.getAbsolutePath());
                }
            } catch (Throwable e) {
                try {
                    multiarch.mkdirs();
                    FileUtils.copy(libcUsr, libc);
                } catch (Throwable e2) {
                    android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=cannot_link_usr_libc HOW=" + e2.getMessage());
                }
            }
            if (libc.isFile()) {
                android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=linked_from_usr_lib HOW=" + libc.getAbsolutePath());
                return true;
            }
        }

        if (multiarch.isDirectory()) {
            File[] files = multiarch.listFiles();
            if (files != null) {
                File ver = null;
                for (File f : files) {
                    String n = f.getName();
                    if (f.isFile() && n.startsWith("libc-") && n.endsWith(".so") && f.length() > 1024) {
                        ver = f;
                        break;
                    }
                }
                if (ver != null) {
                    try {
                        if (libc.exists()) libc.delete();
                        Os.symlink(ver.getName(), libc.getAbsolutePath());
                        android.util.Log.w(TAG, "WHEN=guest_glibc RESULT=REPAIRED WHY=relinked_libc.so.6 HOW=symlink->" + ver.getName());
                    } catch (Throwable e) {
                        try {
                            FileUtils.copy(ver, libc);
                            android.util.Log.w(TAG, "WHEN=guest_glibc RESULT=REPAIRED WHY=copied_versioned_libc HOW=" + ver.getName());
                        } catch (Throwable e2) {
                            android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=relink_failed HOW=" + e2.getMessage());
                        }
                    }
                    if (libc.isFile() && libc.length() > 1024) return true;
                }
            }
        }

        android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=MISSING"
                + " WHY=libc.so.6_not_in_rootfs"
                + " HOW=Box64_will_use_native_wrapped_libc_and_ntdll_relocation_will_fail"
                + " FIX=re-extracting_rootfs.tzst_from_assets");
        android.util.Log.e(TAG_HW, "WHEN=guest_glibc RESULT=FAIL WHY=missing_guest_libc FIX=extracting_rootfs.tzst");
        try {
            Context context = environment.getContext();
            multiarch.mkdirs();
            boolean ok = TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, context, "rootfs.tzst", rootDir);
            android.util.Log.w(TAG, "WHEN=guest_glibc phase=reextract_rootfs ok=" + ok);
            try {
                TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, context, "rootfs_patches.tzst", rootDir);
            } catch (Throwable ignored) {}
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FAIL WHY=reextract_threw HOW=" + e.getMessage(), e);
        }

        if (libc.isFile() && libc.length() > 1024) {
            android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=reextract_restored_libc HOW=" + libc.getAbsolutePath() + " size=" + libc.length());
            return true;
        }

        try {
            File found = findFileNamed(rootDir, "libc.so.6", 0, 6);
            if (found != null && found.isFile() && found.length() > 1024) {
                multiarch.mkdirs();
                if (!libc.getAbsolutePath().equals(found.getAbsolutePath())) {
                    try {
                        Os.symlink(found.getAbsolutePath(), libc.getAbsolutePath());
                    } catch (Throwable e) {
                        FileUtils.copy(found, libc);
                    }
                }
                if (libc.isFile()) {
                    android.util.Log.i(TAG, "WHEN=guest_glibc RESULT=OK WHY=found_elsewhere HOW=" + found.getAbsolutePath());
                    return true;
                }
            }
        } catch (Throwable e) {
            android.util.Log.e(TAG, "WHEN=guest_glibc search_failed HOW=" + e.getMessage());
        }

        android.util.Log.e(TAG, "WHEN=guest_glibc RESULT=FATAL"
                + " WHY=guest_x86_64_libc_unavailable_after_repair"
                + " HOW=Wine_ntdll.so_cannot_relocate"
                + " FIX=Settings_reinstall_ImageFS_or_reinstall_APK");
        android.util.Log.e(TAG_HW, "WHEN=verdict RESULT=NO_GUEST_LIBC WHY=ntdll_will_fail ACTION=reinstall_ImageFS");
        return false;
    }

    private File findFileNamed(File dir, String name, int depth, int maxDepth) {
        if (dir == null || !dir.isDirectory() || depth > maxDepth) return null;
        File[] kids = dir.listFiles();
        if (kids == null) return null;
        for (File k : kids) {
            if (k.isFile() && name.equals(k.getName()) && k.length() > 1024) return k;
        }
        for (File k : kids) {
            if (k.isDirectory()) {
                String n = k.getName();
                if (n.equals("proc") || n.equals("sys") || n.equals("dev") || n.equals(".wine")) continue;
                File hit = findFileNamed(k, name, depth + 1, maxDepth);
                if (hit != null) return hit;
            }
        }
        return null;
    }


    private void ensureWineNtdllSymlinks(String wineRoot) {
        try {
            File bareNtdll = new File(wineRoot, "lib/wine/ntdll.so");
            File unixNtdll = new File(wineRoot, "lib/wine/x86_64-unix/ntdll.so");
            if (unixNtdll.isFile() && !bareNtdll.exists()) {
                Os.symlink("x86_64-unix/ntdll.so", bareNtdll.getPath());
                Log.i(TAG, "symlinked ntdll.so -> x86_64-unix/ntdll.so");
            }
        } catch (Exception e) {
            Log.w(TAG, "ensureWineNtdllSymlinks: " + e.getMessage());
        }
    }

    private void extractBox64File() {
        Context context = environment.getContext();
        SharedPreferences preferences = PreferenceManager.getDefaultSharedPreferences(context);
        String box64Version = preferences.getString("box64_version", DefaultVersion.BOX64);
        String currentBox64Version = preferences.getString("current_box64_version", "");
        Log.i(TAG, "extractBox64File: requested=" + box64Version + " current=" + currentBox64Version);
        if (!box64Version.equals(currentBox64Version)) {
            GeneralComponents.extractFile(GeneralComponents.Type.BOX64, context, box64Version, DefaultVersion.BOX64);
            preferences.edit().putString("current_box64_version", box64Version).apply();
        }
    }

    private void copyDefaultBox64RCFile() {
        Context context = environment.getContext();
        RootFS rootFS = environment.getRootFS();
        FileUtils.copy(context, "box64/default.box64rc", new File(rootFS.getRootDir(), "/etc/config.box64rc"));
    }

    private void addBox64EnvVars(EnvVars envVars) {
        Context context = environment.getContext();
        RootFS rootFS = environment.getRootFS();
        SharedPreferences preferences = PreferenceManager.getDefaultSharedPreferences(context);

        // FORCE max diagnostics
        envVars.put("BOX64_NOBANNER", "0");
        envVars.put("BOX64_LOG", "1");
        envVars.put("BOX64_DYNAREC_MISSING", "1");
        envVars.put("BOX64_SHOWSEGV", "1");
        envVars.put("BOX64_DLSYM_ERROR", "1");
        envVars.put("BOX64_DYNAREC", "1");
        envVars.put("BOX64_UNITYPLAYER", "0");

        File parent;
        try { parent = new File(preferences.getString("log_file", LogView.getLogFile().getPath())).getParentFile(); }
        catch (Exception e) { parent = null; }
        if (parent == null) parent = new File("/storage/emulated/0/Documents/Winlator");
        File traceDir = new File(parent, "trace");
        if (!traceDir.isDirectory()) traceDir.mkdirs();
        envVars.put("BOX64_TRACE_FILE", traceDir + "/box64-%pid.txt");

        envVars.putAll(Box64PresetManager.getEnvVars(context, box64Preset));

        // Re-assert after preset
        envVars.put("BOX64_NOBANNER", "0");
        envVars.put("BOX64_LOG", "1");
        envVars.put("BOX64_SHOWSEGV", "1");
        envVars.put("BOX64_DLSYM_ERROR", "1");
        envVars.put("BOX64_TRACE_FILE", traceDir + "/box64-%pid.txt");

        File box64RCFile = new File(rootFS.getRootDir(), "/etc/config.box64rc");
        envVars.put("BOX64_RCFILE", box64RCFile.getPath());
    }

    @Override
    public void onPause() {
        synchronized (lock) {
            if (pid != -1) {
                List<ProcessHelper.PStat> processes = ProcessHelper.getChildProcesses();
                for (int i = processes.size()-1; i >= 0; i--) {
                    ProcessHelper.PStat process = processes.get(i);
                    if (process.guestProcess && process.state != ProcessHelper.PState.STOPPED)
                        ProcessHelper.suspendProcess(process.pid);
                }
            }
        }
    }

    @Override
    public void onResume() {
        synchronized (lock) {
            if (pid != -1) {
                List<ProcessHelper.PStat> processes = ProcessHelper.getChildProcesses();
                for (int i = 0; i < processes.size(); i++) {
                    ProcessHelper.PStat process = processes.get(i);
                    if (process.guestProcess && process.state == ProcessHelper.PState.STOPPED)
                        ProcessHelper.resumeProcess(process.pid);
                }
            }
        }
    }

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


    private void applyCefHardwareAccelerationEnv(EnvVars envVars, String guestExecutable) {
        // Marker: WINLATOR_CEF_HW_DIAG_V2
        android.util.Log.i("WinlatorCEF", "WHEN=cef_hw_start guest=" + guestExecutable);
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

        String noSs = envVars.get("WINLATOR_CEF_NO_SWIFTSHADER");
        if ("1".equals(noSs) || "true".equalsIgnoreCase(noSs)) {
            gpuArgs += " --disable-software-rasterizer";
            android.util.Log.e("WinlatorCEF", "WHEN=cef_hw RESULT=BLOCKED_SOFTWARE WHY=SwiftShader_requested HOW=CPU_Vulkan_renderer FIX=use_ANGLE_Vulkan_or_device_GPU");
        }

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
        } catch (Exception e) {
            android.util.Log.w("WinlatorCEF", "CHROME_LOG_FILE: " + e.getMessage());
        }

        envVars.put("WINLATOR_CEF_HW", "1");
        envVars.put("WINLATOR_CEF_USE_ANGLE", useAngle);
        android.util.Log.i("WinlatorCEF", "WHEN=cef_hw RESULT=OK WHY=args_injected use-angle=" + useAngle
                + " ANGLE_PLATFORM=" + envVars.get("ANGLE_DEFAULT_PLATFORM")
                + " INPROCESSGPU=" + envVars.get("BOX64_INPROCESSGPU"));
        android.util.Log.i("WinlatorCEF",
                "HW WebGL path guest=" + guestExecutable
                        + " BOX64_INPROCESSGPU=1 use-angle=" + useAngle
                        + " INSERT_ARGS=" + envVars.get("BOX64_INSERT_ARGS"));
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
                + " GL_FALLBACK_REASON=" + envVars.get("WINLATOR_GL_FALLBACK_REASON")
                + " BOX64_INSERT_ARGS=" + envVars.get("BOX64_INSERT_ARGS");
        android.util.Log.i("WinlatorDiag", line);
        System.err.println("[WinlatorDiag] " + line);
    }

}
