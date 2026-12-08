#!/bin/bash
set -euo pipefail
ROOT="${1:?winlator root}"
PH="$ROOT/app/app/src/main/java/com/winlator/core/ProcessHelper.java"
python3 - <<PY
from pathlib import Path
p = Path(r"""$PH""")
t = p.read_text()
if "WinlatorGuest" in t and "redirectOutput" not in t:
    print("ProcessHelper already captures logs")
elif 'redirectOutput(new File("/dev/null")' in t:
    t = t.replace(
        'if (debugCallbacks.isEmpty()) processBuilder.redirectOutput(new File("/dev/null")).redirectErrorStream(true);',
        'processBuilder.redirectErrorStream(true); // always capture guest logs')
    t = t.replace(
        '''            if (!debugCallbacks.isEmpty()) {
                createDebugThread(process.getInputStream());
                createDebugThread(process.getErrorStream());
            }''',
        '''            createDebugThread(process.getInputStream());''')
    old = '''                    synchronized (debugCallbacks) {
                        if (!debugCallbacks.isEmpty()) {
                            for (Callback<String> callback : debugCallbacks) callback.call(line);
                        }
                        else if (MainActivity.DEBUG_MODE) System.out.println(line);
                    }'''
    new = '''                    android.util.Log.i("WinlatorGuest", line);
                    synchronized (debugCallbacks) {
                        if (!debugCallbacks.isEmpty()) {
                            for (Callback<String> callback : debugCallbacks) callback.call(line);
                        }
                    }'''
    if old not in t:
        raise SystemExit('debug thread body not found')
    t = t.replace(old, new, 1)
    p.write_text(t)
    print("ProcessHelper patched for log capture")
else:
    raise SystemExit('unexpected ProcessHelper — abort')
PY
