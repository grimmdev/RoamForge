# Bundled Android Native Runtime (`proot`)

Android 10+ enforces W^X and prevents executing downloaded binaries from writable app data storage. To enable offline on-device slicing with the downloaded Ubuntu 24.04 ARM64 rootfs and official `aarch64` OrcaSlicer AppImage, place these ARM64 binaries here:

```text
android/app/src/main/jniLibs/arm64-v8a/
  libproot.so
  libtalloc.so
```

`android/app/build.gradle.kts` enables `useLegacyPackaging = true` so Android extracts them into `applicationInfo.nativeLibraryDir` as executable files.

Everything large (the Ubuntu 24.04 ARM64 rootfs and official `OrcaSlicer_Linux_AppImage_Ubuntu2404_aarch64_*.AppImage`) is downloaded on first run inside RoamForge rather than shipped in the APK.

If `libproot.so` is not present, RoamForge automatically falls back to your configured **RoamForge Slice Server** (`server/`) URL.
