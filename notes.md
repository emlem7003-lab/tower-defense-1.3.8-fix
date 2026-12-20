# Com2uS Tower Defense (1.3.8, 2009–2012) on Waydroid: graphics fix

Package: `com.com2us.towerdefense.normal.freefull.google.global.android.common`
Host: Linux Mint 22.3, Intel Raptor Lake iGPU, Waydroid (LineageOS 20 / Android 13, x86_64), ARM translation via Houdini or libndk_translation.

## The problem

The game ran, but most graphics were missing. Images drew as **white boxes** and text labels drew as **black blocks**, one per letter. Java-rendered text, such as tower descriptions, displayed fine. Most buttons were invisible, and after login there was a long **black screen with music**.

## Root causes and fixes

### 1. Native code can't handle the modern APK path (the missing graphics)

The game loads images by asking Java for each image's offset inside the APK (`WrapperJinterface.GetFileOffsetAndLength`). The native engine then opens the **APK file itself** using the path from `appInfo.sourceDir`.

On modern Android that path is long and randomized:

```
/data/app/~~BypyNDV_Al_uwuL0wFxA5Q==/com.com2us.towerdefense.normal.freefull.google.global.android.common-Ky5hJMEqYp5Tv67yE29bsg==/base.apk   (139 chars)
```

In 2010 it was about 80 characters (`/data/app/<package>-1.apk`). The native code (`libgame.so`) evidently can't use a path this long. The most likely cause is a fixed-size buffer, though the exact native limit was never inspected. Every image read failed silently, so no PNG art was ever uploaded to OpenGL, and the game drew untextured quads instead.

**Fix:** report a short path that points at the same file.
- A smali patch in `com/com2us/towerdefense/MainActivity.smali` replaces the argument of `WrapperData.setApkFilePath(...)` with the constant `"/data/local/tmp/td.apk"`.
- A symlink `/data/local/tmp/td.apk` points to the real APK.

**The real APK path changes on every install, so recreate the symlink after each (re)install:**

```bash
APK=$(echo "pm path com.com2us.towerdefense.normal.freefull.google.global.android.common" | sudo waydroid shell | tr -d '\r' | sed 's/^package://')
echo "ln -sf $APK /data/local/tmp/td.apk; chmod 711 /data/local/tmp; ls -l /data/local/tmp/td.apk" | sudo waydroid shell
```

*Possible improvement (untested):* have the app create the symlink itself in its own data folder, such as `/data/user/0/<package>/files/a.apk`, about 93 characters, with `android.system.Os.symlink(sourceDir, ...)` before calling `setApkFilePath`. That would remove the root step after reinstalls.

### 2. Two-minute black screen: dead server called on the render thread

`com.com2us.ManagerPage.InformationSendForManagerPage` is called from inside `nativeRender`, on the GL thread. It makes an HTTP request to `td.com2us.net` (112.175.60.85), which is dead. The connect hung for about **2 min 17 s** before timing out, and the screen stayed black the whole time.

**Fix:** an Android hosts entry that makes the connection fail instantly.

```bash
echo "cat /system/etc/hosts" | sudo waydroid shell > ~/hosts
echo "127.0.0.1 td.com2us.net" >> ~/hosts
sudo mkdir -p /var/lib/waydroid/overlay/system/etc
sudo cp ~/hosts /var/lib/waydroid/overlay/system/etc/hosts
# restart Waydroid
```

### 3. Free-memory overflow (real bug, but not the visible cause)

`WrapperJinterface.GetFreeMemory()` returns `(int) mi.availMem`. With about 25 GB free on the host, that wrapped to **−69 MB**.

**Fix:** a smali patch so `GetFreeMemory()` returns a constant 512 MB (`const/high16 v0, 0x20000000`). Keep it. The game shouldn't be told it has negative memory.

## Hub (login) server

The original hub servers are dead. The patched APK (`aligned.apk`, built with apktool from `game_src`) does three things:
- forces `http://` instead of `https://` in `RosemaryWSAuth` / `RosemaryWSAccount` (the `const-string "https://"` values were replaced with `"http://"`),
- points the hub at **`10.0.2.2:8080`**, Google's emulator alias for the host,
- is answered by `~/tdle/hubserver.py`, which replies to each request type with `result` = `100`.

On **Waydroid**, give the host that address once per boot. It's already appended to `~/bin/start-waydroid.sh`:

```bash
sudo ip addr add 10.0.2.2/32 dev waydroid0
```

In **Google's Android emulator**, `10.0.2.2` already means the host, so no step is needed.

## Building the fixed APK

Starting from a decoded copy of the hub-patched APK (`~/td_log`, made with `apktool d -f aligned.apk -o ~/td_log`), with the smali patches above applied:

```bash
cd ~
apktool b td_log -o td_log.apk
zipalign -p -f 4 td_log.apk td_log-aligned.apk
apksigner sign --ks ~/Downloads/tower_defense/my.keystore --ks-pass pass:android --out td_log-signed.apk td_log-aligned.apk
unzip -v td_log-signed.apk | grep game_res | awk '{print $2}' | sort | uniq -c   # must say "440 Stored"
echo "pm uninstall com.com2us.towerdefense.normal.freefull.google.global.android.common" | sudo waydroid shell
waydroid app install ~/td_log-signed.apk      # approve the prompt inside Waydroid
# then recreate the /data/local/tmp/td.apk symlink (section 1)
```

Notes:
- **Don't mark the APK debuggable.** Debuggable apps get strict JNI checking ("CheckJNI"), and the game crashes in `HubConstant.callHubAddUserData` (`GetStringUTFChars received NULL jstring`).
- The `td_log` build also contains a debug patch in `WrapperJinterface.GetFileDescriptor` that logs each requested asset (logcat tag `tdfile`) and prints `openFd` exceptions. It's harmless and can be removed. The three `FileNotFoundException`s for `diamond_lock.png`, `sale_00.png` and `sale_01.png` are online promo images that were never in the APK.
- Assets must stay **Stored** (uncompressed) in the APK, because the engine reads them directly from the APK file.

## What was ruled out along the way

| Suspect | Result |
|---|---|
| GPU driver (Mesa vs ANGLE) | Same symptoms, not the cause |
| ARM translator (Houdini vs libndk_translation) | Same symptoms, not the cause |
| PNG format (RGBA vs 8-bit indexed) | Converting every PNG changed nothing |
| Texture filters, format/internal-format mismatch, wrap modes | Every GL constant checked was valid |
| `texture.store` swap file | Opens and works normally |
| Asset compression in the APK | Assets stored uncompressed in both the original and the patched APK |
| GL errors | A trace of more than 160,000 draw calls showed zero GL errors |

The decisive evidence came from a GLES 1 driver wrapper (`tdgl1`). It showed that the game uploaded only Java-rendered text textures and never any PNG art. Logging in `GetFileDescriptor` then showed that the asset names and offsets were correct, which left the APK path as the remaining variable. Shortening it fixed everything.

## Tools written during debugging

| File | Purpose | Status |
|---|---|---|
| `tdlog.sh` | Captures a filtered logcat for the game | Works |
| `DumpFuncs.java` | Ghidra headless script: decompile by name, `?name` list, `@addr:n` dump words, `^name` list callers | Works |
| `gltrace.js` | Frida GL tracer | Frida crashes translated (Houdini or libndk) processes, so unusable here |
| `tdtrace.c` | Android GLES debug layer | Loads, but Android doesn't route GLES 1 contexts through layers |
| `tdgl1.c` | Stand-in for `/vendor/lib/egl/libGLESv1_CM_mesa.so` that logs GLES 1 calls and forwards to Mesa | Works. This produced the breakthrough |

## Debug changes still on the system, and how to undo them

These were only needed for diagnosis. Remove them unless you plan to keep debugging.

```bash
# 1. GLES1 logging wrapper (adds per-draw overhead). Remove it, then restart Waydroid
sudo rm /var/lib/waydroid/overlay/vendor/lib/egl/libGLESv1_CM_mesa.so

# 2. GLES debug-layer settings and layer file
echo "settings delete global enable_gpu_debug_layers; settings delete global gpu_debug_app; settings delete global gpu_debug_layers_gles" | sudo waydroid shell
sudo rm -rf ~/.local/share/waydroid/data/local/debug/gles

# 3. ro.debuggable (was set to 1 so layers could load into a non-debuggable app)
sudo sed -i 's/^ro.debuggable=1$/ro.debuggable=0/' /var/lib/waydroid/waydroid_base.prop /var/lib/waydroid/waydroid.prop

# 4. Unmodified zygote rc copy left in the overlay
sudo rm -f /var/lib/waydroid/overlay/system/etc/init/hw/init.zygote64_32.rc

# 5. Earlier experiment: Mesa debug property (if still set)
echo "setprop mesa.mesa_debug ''" | sudo waydroid shell
```

Keep these:
- the **hosts overlay** (`/var/lib/waydroid/overlay/system/etc/hosts`),
- the **`/data/local/tmp/td.apk` symlink**,
- the **`10.0.2.2` address** in the start script.

The ARM translator is now **libndk_translation**. Either translator works with the fix, and `waydroid_script` can switch back to Houdini.

Restart Waydroid after removing overlay files or changing properties.
