#!/usr/bin/env bash
# Builds a self-contained Com2uS Tower Defense 1.3.8 APK
# (graphics fix, built-in hub server, no root, no host setup).
#
# Usage: bash build_portable.sh [input.apk]
#   input: the ORIGINAL tower-defense 1.3.8 APK (fixes.diff is applied to it),
#          or an already fixed build (default: ~/td_backup/td-installed.apk)
#   keystore: KS=/path (password KS_PASS, default "android");
#             if missing, a new one is created at ~/.td_portable.keystore
#   output: ~/td_portable_build/td-portable.apk
set -euo pipefail

PKG=com.com2us.towerdefense.normal.freefull.google.global.android.common
ORIG_SHA=cf0eba2d6e09aedbfac5d494b9f8f5f65a6b1222879219e03f71e8101e24ed1d
SRC_APK=${1:-$HOME/td_backup/td-installed.apk}
KS_PASS=${KS_PASS:-android}
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HOME/td_portable_build
SDK=${ANDROID_HOME:-$HOME/Android/Sdk}

die() { echo "ERROR: $*" >&2; exit 1; }

[ -f "$SRC_APK" ] || die "input APK not found: $SRC_APK"
for t in apktool zipalign apksigner keytool zip unzip patch python3 sha256sum; do
    command -v "$t" >/dev/null || die "missing tool: $t"
done
if [ ! -f "$HERE/LocalHub.dex" ]; then
    # no prebuilt dex: compile LocalHub.java, which needs the Android SDK
    BT=$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -1)
    D8="${BT:-}d8"
    AJAR=$(ls "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1)
    [ -x "$D8" ] || die "no LocalHub.dex, and d8 not found in $SDK/build-tools (install: sdkmanager \"build-tools;35.0.0\")"
    [ -f "$AJAR" ] || die "no LocalHub.dex, and android.jar not found in $SDK/platforms (install: sdkmanager \"platforms;android-35\")"
fi

# keystore: given one, the default backup one, or a fresh one
if [ -n "${KS:-}" ]; then
    [ -f "$KS" ] || die "keystore not found: $KS"
elif [ -f "$HOME/td_backup/my.keystore" ]; then
    KS=$HOME/td_backup/my.keystore
else
    KS=$HOME/.td_portable.keystore
    if [ ! -f "$KS" ]; then
        echo "creating signing key $KS"
        keytool -genkeypair -keystore "$KS" -alias td -keyalg RSA -keysize 2048 -validity 10000 \
            -storepass "$KS_PASS" -keypass "$KS_PASS" -dname "CN=td-portable" >/dev/null
    fi
fi
echo "input:    $SRC_APK"
echo "keystore: $KS"

rm -rf "$OUT/src" "$OUT/classes" "$OUT/dex"
mkdir -p "$OUT/classes" "$OUT/dex"

echo "== 1/7 decode (code only; takes a minute or two, no output is normal)"
apktool d -r -f "$SRC_APK" -o "$OUT/src" >/dev/null 2>&1 || die "apktool decode failed"

echo "== 2/7 base fixes"
if [ "$(sha256sum "$SRC_APK" | cut -d' ' -f1)" = "$ORIG_SHA" ]; then
    [ -f "$HERE/fixes.diff" ] || die "original APK given but fixes.diff is missing next to this script"
    patch -p1 -d "$OUT/src" --no-backup-if-mismatch < "$HERE/fixes.diff" \
        || die "fixes.diff did not apply cleanly (different apktool version? this was made with apktool 2.7.0)"
    echo "   original 1.3.8 detected: fixes.diff applied"
elif grep -rqs '"/data/local/tmp/td.apk"\|"/data/data/'"$PKG"'/a"' "$OUT"/src/smali*/com/com2us/towerdefense/; then
    echo "   already-fixed build detected: base fixes present"
else
    die "this APK is neither the original 1.3.8 (sha256 $ORIG_SHA) nor a fixed build"
fi

echo "== 3/7 portable patches"
python3 -I "$HERE/patch_smali.py" "$OUT/src" "$PKG"

if [ -f "$HERE/LocalHub.dex" ]; then
    echo "== 4/7 LocalHub: using prebuilt LocalHub.dex"
    cp "$HERE/LocalHub.dex" "$OUT/dex/classes.dex"
else
    echo "== 4/7 compile LocalHub"
    javac --release 11 -Xlint:-options -cp "$AJAR" -d "$OUT/classes" "$HERE/LocalHub.java"
    "$D8" --release --min-api 21 --lib "$AJAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
    [ -f "$OUT/dex/classes.dex" ] || die "d8 produced no dex"
    cp "$OUT/dex/classes.dex" "$HERE/LocalHub.dex" 2>/dev/null && echo "   saved LocalHub.dex for future builds"
fi

echo "== 5/7 build"
apktool b "$OUT/src" -o "$OUT/built.apk" >/dev/null 2>&1 || die "apktool build failed (run: apktool b $OUT/src)"
N=$(unzip -Z1 "$OUT/built.apk" | grep -cE '^classes[0-9]*\.dex$')
EXTRA="classes$((N + 1)).dex"
cp "$OUT/dex/classes.dex" "$OUT/dex/$EXTRA"
(cd "$OUT/dex" && zip -q "$OUT/built.apk" "$EXTRA")
echo "   added LocalHub as $EXTRA"

echo "== 6/7 align + sign"
zipalign -p -f 4 "$OUT/built.apk" "$OUT/aligned.apk"
apksigner sign --ks "$KS" --ks-pass "pass:$KS_PASS" --out "$OUT/td-portable.apk" "$OUT/aligned.apk"
rm -f "$OUT/td-portable.apk.idsig"

echo "== 7/7 checks"
apksigner verify "$OUT/td-portable.apk" && echo "   signature OK"
unzip -v "$OUT/td-portable.apk" | grep game_res | awk '{print $2}' | sort | uniq -c | sed 's/^/   assets: /'
unzip -Z1 "$OUT/td-portable.apk" | grep -E '^classes[0-9]*\.dex$' | sed 's/^/   dex: /'

echo
echo "built: $OUT/td-portable.apk"
