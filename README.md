# Portable build: Com2uS Tower Defense 1.3.8

Builds a self-contained APK from either the **original** `tower-defense` 1.3.8 APK or an already fixed build:

- **Built-in hub server.** A small Java class (`LocalHub`) runs the old Com2uS hub replies on `127.0.0.1:8080` inside the game. You don't need `hubserver.py`, a laptop, or Termux.
- **No root, no symlink step.** On every start the game creates its own short link to the APK, `/data/data/<package>/a`. The engine can't handle the long modern APK path.
- **No 2-minute stall.** The dead `td.com2us.net` request goes to the built-in server and gets an instant reply. You don't need a hosts-file edit.
- **The earlier fixes are included** (`fixes.diff`): the hub patches, the free-memory fix and the shop patch. The game's assets stay uncompressed.

## Files

| File | Purpose |
|---|---|
| `build_portable.sh` | Decodes, patches, compiles, rebuilds and signs |
| `fixes.diff` | The earlier fixes as a patch against the original 1.3.8 code (hub, memory, shop, APK-path hook) |
| `patch_smali.py` | The smali edits: short path, onCreate hook, hub address, td.com2us.net |
| `LocalHub.java` | The APK-link helper and the built-in hub server (source) |
| `LocalHub.dex` | The same, compiled, so builders don't need the Android SDK |

## Requirements (on the Linux machine that builds it)

- `apktool` (made with **2.7.0**; other versions may decode slightly differently, and then `fixes.diff` won't apply), `zipalign`, `apksigner`, `zip`, `unzip`, `patch`, `python3`, and a JDK with `javac` and `keytool` (11 or newer)
- **No Android SDK needed** when `LocalHub.dex` (the compiled `LocalHub.java`) is in the folder. Without it, the script compiles `LocalHub.java`, which needs `javac` plus the Android SDK in `~/Android/Sdk` with build-tools and a platform (`sdkmanager "build-tools;35.0.0" "platforms;android-35"`).
- Input: your own copy of the original `tower-defense` 1.3.8 APK (sha256 `cf0eba2d6e09aedbfac5d494b9f8f5f65a6b1222879219e03f71e8101e24ed1d`), or an already fixed build.
- Signing key: if you don't have one (`KS=/path/to.keystore`), a new one is created at `~/.td_portable.keystore`. Updating an installed copy needs the same key it was signed with. A different key means uninstalling first, which deletes progress.

## Build

```bash
bash build_portable.sh /path/to/tower-defense-1-3-8.apk
# with no argument it uses ~/td_backup/td-installed.apk
```

The output is `~/td_portable_build/td-portable.apk`. Step 1 takes a minute or two without printing anything, so don't interrupt it. Step 3 must end with `all smali patches applied`. Step 7 should show `440 Stored` and an extra `classesN.dex`.

## Install

**Waydroid** (updates the existing app, so progress is kept, because it's the same keystore):

```bash
waydroid app install ~/td_portable_build/td-portable.apk
```

**Phone:**

1. **Check for 32-bit ARM support first.** Run `adb shell getprop ro.product.cpu.abilist`. The list must include `armeabi-v7a`. Phones that are 64-bit only can't run this game.
2. Copy the APK to the phone and install it, allowing "install unknown apps" when asked.
3. On **Android 14 or newer**, installing apps built for very old Android versions is blocked (`INSTALL_FAILED_DEPRECATED_SDK_VERSION`). Install over USB instead:
   ```bash
   adb install --bypass-low-target-sdk-block td-portable.apk
   ```

## Checking it works

```bash
adb logcat -s tdfix        # Waydroid: echo "logcat -d -s tdfix" | sudo waydroid shell
```

Expected lines:
- `apk link /data/data/.../a -> /data/app/.../base.apk`
- `hub listening on 127.0.0.1:8080`
- one line per hub request, such as `POST /hub/func/auth.func ... type=sessionkey_login`

If the art is missing (white boxes), look for `could not create apk link`. If the login fails, look for `hub server stopped`, which usually means something else already uses port 8080.

## Notes

- Built-in hub identity: uid 10001, nickname `player`. Game progress is stored by the game itself, not by the hub.
- The old setup pieces (the `10.0.2.2` address, `hubserver.py`, the `/data/local/tmp/td.apk` symlink and the hosts overlay) are no longer needed for this build. They're harmless to leave in place.
- This is a modified copy of Com2uS's game. Keep it for personal use, and if you share anything, share the scripts rather than the APK.
- Untested on real phone GPUs. The root cause was the APK path, not graphics, so it should render, but no phone has been tried yet.
