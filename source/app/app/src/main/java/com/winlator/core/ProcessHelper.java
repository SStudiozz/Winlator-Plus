package com.winlator.core;

import android.os.Process;
import android.system.Os;

import androidx.annotation.NonNull;

import com.winlator.MainActivity;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Scanner;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;

public abstract class ProcessHelper {
    public enum PState {RUNNING, SLEEPING, WAITING, ZOMBIE, STOPPED, DEAD, OTHER}
    private static final ArrayList<Callback<String>> debugCallbacks = new ArrayList<>();
    private static final byte SIGCONT = 18;
    private static final byte SIGSTOP = 19;

    public static class PStat {
        public int pid = 0;
        public String name = "";
        public PState state = PState.OTHER;
        public int parentPID = 0;
        public boolean guestProcess = false;

        @NonNull
        @Override
        public String toString() {
            return pid+" "+name+" "+state+" "+parentPID+" "+guestProcess;
        }
    }

    public static void suspendProcess(int pid) {
        Process.sendSignal(pid, SIGSTOP);
    }

    public static void resumeProcess(int pid) {
        Process.sendSignal(pid, SIGCONT);
    }

    public static int exec(String command) {
        return exec(command, null);
    }

    public static int exec(String command, EnvVars envVars) {
        return exec(command, envVars, null);
    }

    public static int exec(String command, EnvVars envVars, File workingDir) {
        return exec(command, envVars, workingDir, null);
    }

    public static int exec(String command, EnvVars envVars, File workingDir, Callback<Integer> terminationCallback) {
        int pid = -1;
        try {
            ProcessBuilder processBuilder = (new ProcessBuilder(splitCommand(command))).directory(workingDir);
            // ALWAYS keep stdout/stderr — black screens and ntdll crashes are otherwise invisible.
            processBuilder.redirectErrorStream(true);

            Map<String, String> environment = processBuilder.environment();
            if (envVars != null) {
                for (String name : envVars) environment.put(name, envVars.get(name));
            }

            java.lang.Process process = processBuilder.start();
            Field pidField = process.getClass().getDeclaredField("pid");
            pidField.setAccessible(true);
            pid = pidField.getInt(process);
            pidField.setAccessible(false);

            // Always pump process output into logcat + any UI debug callbacks
            createDebugThread(process.getInputStream());

            if (terminationCallback != null) createWaitForThread(process, terminationCallback);
        }
        catch (Exception e) {
            android.util.Log.e("ProcessHelper", "exec failed: " + e.getMessage(), e);
        }
        return pid;
    }

    private static void createDebugThread(final InputStream inputStream) {
        Executors.newSingleThreadExecutor().execute(() -> {
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(inputStream))) {
                String line;
                while ((line = reader.readLine()) != null) {
                    android.util.Log.i("WinlatorGuest", line);
                    synchronized (debugCallbacks) {
                        if (!debugCallbacks.isEmpty()) {
                            for (Callback<String> callback : debugCallbacks) callback.call(line);
                        }
                    }
                }
            }
            catch (IOException e) {
                android.util.Log.e("WinlatorGuest", "stream read failed: " + e.getMessage());
            }
        });
    }

    private static void createWaitForThread(java.lang.Process process, final Callback<Integer> terminationCallback) {
        Executors.newSingleThreadExecutor().execute(() -> {
            try {
                int status = process.waitFor();
                terminationCallback.call(status);
            }
            catch (InterruptedException e) {}
        });
    }

    public static void removeAllDebugCallbacks() {
        synchronized (debugCallbacks) {
            debugCallbacks.clear();
        }
    }

    public static void addDebugCallback(Callback<String> callback) {
        synchronized (debugCallbacks) {
            if (!debugCallbacks.contains(callback)) debugCallbacks.add(callback);
        }
    }

    public static void removeDebugCallback(Callback<String> callback) {
        synchronized (debugCallbacks) {
            debugCallbacks.remove(callback);
        }
    }

    public static List<PStat> getChildProcesses() {
        return getChildProcesses(android.os.Process.myPid());
    }

    public static List<PStat> getChildProcesses(int ppid) {
        ArrayList<PStat> processes = new ArrayList<>();
        File[] files = (new File("/proc")).listFiles();
        if (files == null) return processes;

        for (File file : files) {
            try {
                int pid = Integer.parseInt(file.getName());
                PStat pstat = getProcessInfo(pid);
                if (pstat != null && pstat.parentPID == ppid) {
                    processes.add(pstat);
                    processes.addAll(getChildProcesses(pid));
                }
            }
            catch (NumberFormatException e) {}
        }
        return processes;
    }

    public static PStat getProcessInfo(int pid) {
        try {
            File file = new File("/proc/"+pid+"/stat");
            if (!file.isFile()) return null;
            String[] parts;
            try (Scanner scanner = new Scanner(new FileInputStream(file))) {
                parts = scanner.nextLine().split(" ");
            }

            PStat pstat = new PStat();
            pstat.pid = pid;
            pstat.name = parts[1].substring(1, parts[1].length()-1);
            pstat.parentPID = Integer.parseInt(parts[3]);
            char state = parts[2].charAt(0);
            switch (state) {
                case 'R': pstat.state = PState.RUNNING; break;
                case 'S': pstat.state = PState.SLEEPING; break;
                case 'D': pstat.state = PState.WAITING; break;
                case 'Z': pstat.state = PState.ZOMBIE; break;
                case 'T': pstat.state = PState.STOPPED; break;
                case 'X': pstat.state = PState.DEAD; break;
                default: pstat.state = PState.OTHER; break;
            }
            pstat.guestProcess = pstat.name.equals("box64") || pstat.name.equals("wine") || pstat.name.equals("wineserver");
            return pstat;
        }
        catch (Exception e) {}
        return null;
    }

    public static String[] splitCommand(String command) {
        return command.split("(?<!\\\\) ");
    }
}
