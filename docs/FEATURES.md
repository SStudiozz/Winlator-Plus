# Winlator-Plus feature status

## Verified implementation

### Box64 0.4.5-1

The build workflow checks out the exact `v0.4.5-1` source, applies the project patches, regenerates wrappers using the upstream CMake argument shape, and verifies the ARM64 binary identity.

### Android guest startup compatibility

Android Box64 builds retain the host-side `my___libc_init` entrypoint and additionally compile the normal guest `my___libc_start_main` wrapper. This addresses the observed failure sequence where Wine's loader imported `__libc_start_main@GLIBC_2.34`, Box64 could not resolve `my___libc_start_main`, and relocation processing aborted before Wine started.

### DynaCache and slow-time

DynaCache remains enabled through the existing UPC launch integration. Slow-time remains an optional guest clock feature. Neither feature is used as a substitute for fixing startup compatibility.

### Runtime migration

The app changes its runtime identity to `0.4.5-1-upc-slowtime`. A legacy `0.4.4` preference is migrated without deleting containers or their per-container cache directories.

## Not currently promised

The project does not currently promise universal Vulkan/DXVK success on Mali, frame generation, global shader removal, automatic texture downscaling, or a fixed FPS target across all games. These require separate implementations and device-specific validation.

## Recommended test sequence

1. Launch a small native Windows utility.
2. Launch a simple 2D application.
3. Test the same application with DynaCache disabled and enabled.
4. Test slow-time only after ordinary startup works.
5. Compare WineD3D, VirGL, and Vulkan/DXVK separately, recording the driver and container settings.
