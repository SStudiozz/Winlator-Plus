# Third-party components (Winlator-Plus)

## Wine Gecko 2.47.4

- **What:** HTML engine used by Wine (`mshtml`) for pages and some CEF/installer UI
- **Files:** `wine-gecko-2.47.4-x86.msi`, `wine-gecko-2.47.4-x86_64.msi`
- **Install path:** container rootfs `usr/share/wine/gecko/` (Wine appwiz shared location)
- **Source:** [WineHQ Gecko](https://dl.winehq.org/wine/wine-gecko/2.47.4/)
- **License:** MPL / Wine project terms for wine-gecko

## Microsoft Visual C++ 2015–2022 Redistributable (vcrun2015 component)

- **What:** Native runtime DLLs (`msvcp140`, `vcruntime140`, …) packaged as Winlator `wincomponents/vcrun2015.tzst`
- **Source installers:**
  - https://aka.ms/vs/17/release/vc_redist.x86.exe
  - https://aka.ms/vs/17/release/vc_redist.x64.exe
- **Documentation:** [Latest supported Visual C++ redistributable downloads](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)
- **Copyright:** © Microsoft Corporation
- **Redistribution:** Under the Microsoft Visual C++ Redistributable license, for running Windows applications on Wine/Winlator

## Google ANGLE (ANGLE Vulkan renderer)

- **What:** OpenGL ES on Vulkan (`libEGL_angle`, `libGLESv2_angle`, `libGLESv1_CM_angle`, `libfeature_support_angle`)
- **Project:** https://github.com/google/angle
- **Winlator package:** `graphics_driver/angle-2.1.tzst` → rootfs `usr/lib/angle/`
- **Backend:** `ANGLE_DEFAULT_PLATFORM=vulkan` using the selected Vulkan ICD (Turnip / system)
- **Prebuilt packaging:** Community angle-android aarch64 builds (e.g. Termux / ar37-rs packaging)
- **License:** BSD-style (ANGLE / Chromium third-party notices)

## Upstream Winlator / Wine / Box64

See the main project README and upstream licenses for Wine, Box64, DXVK, VKD3D, and Winlator.
