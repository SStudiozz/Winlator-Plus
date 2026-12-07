# Patched Winlator source (source of truth)

These files are the real, edited upstream sources used by the APK build.

Layout mirrors Bruno Silva’s Winlator tree. CI clones `v11.2.0`, then copies
everything under this directory over the clone:

```
cp -a source/. winlator-11.2-complete/
```

## Contents

| Path | Purpose |
|------|---------|
| `GuestProgramLauncherComponent.java` | UPC env, Bionic-first `LD_LIBRARY_PATH`, Wine `x86_64-unix` on `BOX64_LD_LIBRARY_PATH`, `WINEDLLPATH` |
| `UPCManager.java` | Per-container Box64 DynaCache |
| `DefaultVersion.java` | Box64 `0.4.5-1-upc-slowtime` |
| `WinlatorDocumentsProvider.java` + `AndroidManifest.xml` | Files sidebar |
| `gladio/**` | Transport opts (prefix slice, index cache, `gl_send`, texture batch) |
| `request_handler.c` | Server-side texture batch (read from `inputBuffer`) |

Edit these files directly. Do not rely on `apply-*.sh` for production changes;
those scripts are historical and optional helpers only.
