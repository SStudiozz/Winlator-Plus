# Winlator-Plus

A practical, performance-focused **Winlator derivative** for Android devices, with special attention to Mali GPUs and reliable Box64-based Windows application startup.

Winlator-Plus is based on the original [Winlator project by Bruno Silva (`brunodev85` / BrunoSX)](https://github.com/brunodev85/winlator) and its contributors. This repository credits the upstream author and does not claim ownership of Winlator. See [UPSTREAM.md](UPSTREAM.md) for attribution and licensing details.

> **Status:** Active development. The repository contains the build metadata, patch set, and CI workflows. CI clones the credited upstream Winlator 11.2.0 source and applies the documented changes.

## What is included

Winlator-Plus currently includes only features that are implemented in source or build tooling and have a clear runtime purpose:

- **Box64 0.4.5-1 runtime integration** with the upstream DynaCache support retained.
- **Per-container UPC DynaCache configuration** with isolated cache folders, compression, size limits, and launch-time environment setup.
- **Optional slow-time support** through the custom guest clock wrappers and `BOX64_SLOWTIME_FILE` control.
- **Android guest startup compatibility patch** that exports the missing `my___libc_start_main` wrapper required by x86_64 Wine/glibc programs importing `__libc_start_main@GLIBC_2.34`.
- **Gladio command-transport optimizations** — eliminate unused DrawArrays vertex prefix copies, pack indexed client-side vertex ranges, gather legacy per-vertex uploads, and batch ring-buffer header+payload into a single transaction.
- **Box64 host linker fix** so Android’s dynamic linker resolves the aarch64 Box64 binary against Bionic (`/system/lib64`) instead of the guest GNU ld script at `rootfs/usr/lib/libc.so` (avoids “bad ELF magic: 2f2a2047”).
- **Runtime identity and migration handling** so a previously mislabeled 0.4.4 preference cannot keep selecting a stale Box64 runtime.
- **Launch provenance diagnostics** for Box64, Wine, prefixes, paths, and relevant Unix/Windows DLL files.
- **Winlator Files sidebar provider** for exposing Winlator storage through Android's system file picker.
- Existing touch, input, container, graphics-driver, and launcher behavior from the Winlator 11.2 base are preserved unless explicitly changed by the patches in this repository.

## Deliberately excluded

The project does **not** claim universal frame generation, global shader stripping, automatic texture conversion, fake memory/heap controls, or guaranteed 50–60 FPS. Those ideas require per-game testing and are not included until they have a real implementation and measurable compatibility evidence.

## Repository layout

- `.github/workflows/build-box64-slowtime.yml` — builds and publishes the Android ARM64 Box64 runtime.
- `.github/workflows/build-modified-winlator.yml` — injects the runtime into the complete Winlator source and builds the APK.
- `box64-slowtime.patch` — slow-time and guest clock wrapper changes.
- `box64-android-start-main.patch` — Android guest `__libc_start_main` compatibility fix.
- `apply-upc-cache.sh` — UPC per-container DynaCache integration.
- `apply-roblox-diagnostics.sh` — launch provenance diagnostics.
- `apply-documents-provider.sh` — Android Files sidebar provider integration.
- `apply-gladio-opts.sh` + `patches/gladio-*.new` / `patches/gladio-gl_calls.patch` — Gladio transport optimizations.

## Building

The normal build is performed through GitHub Actions:

1. Run **Build Box64 0.4.5-1 UPC Slow-Time Runtime**.
2. After the Box64 runtime asset is published, run **Build Modified Winlator APK**.
3. Download the APK from the workflow artifact or the generated prerelease.

The APK workflow clones Bruno Silva’s public `v11.2.0` Winlator source with its submodules. It then applies the Winlator-Plus integrations and checks the actual Box64 version, DynaCache and slow-time strings, the Android startup wrapper, and the absence of the stale `box64-0.4.4.tzst` asset name.

## Testing priority

Test basic Windows applications first. If a launch fails, capture the Winlator log and include the device model, Android version, container graphics driver, Wine version, and Box64 startup lines. Graphics performance work should only be evaluated after the application reaches Wine successfully.

## Upstream and licensing

Winlator-Plus is a derivative project based on Bruno Silva’s Winlator and should be used in accordance with the licenses of Winlator, Box64, Wine, graphics drivers, and every bundled component. The canonical Winlator repository is LGPL-2.1 licensed. See [UPSTREAM.md](UPSTREAM.md) and the upstream repository for the complete notices. Do not redistribute proprietary Windows applications or runtimes without permission.

## Contributions

Bug reports and focused patches are welcome. Please avoid presenting experimental performance ideas as working features; include reproducible device details and logs instead.
