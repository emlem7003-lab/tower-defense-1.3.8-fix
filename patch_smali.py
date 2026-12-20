#!/usr/bin/env python3
"""Smali patches for the portable Tower Defense build.

Usage: patch_smali.py <apktool-decoded-dir> <package-name>

Expects the input to already contain the earlier fixes (hub patch, short-path patch,
GetFreeMemory fix, shop patch), i.e. a decode of the working build from Waydroid.
"""
import glob
import os
import re
import sys

work, pkg = sys.argv[1], sys.argv[2]
files = glob.glob(os.path.join(work, "smali*", "**", "*.smali"), recursive=True)
if not files:
    sys.exit("no smali files found under " + work)

HOOK = "Lcom/emlem/tdfix/LocalHub;->start(Landroid/content/Context;)V"
link = "/data/data/%s/a" % pkg
problems = []


def rw(path, fn):
    with open(path, encoding="utf-8") as f:
        s = f.read()
    new = fn(s)
    if new != s:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new)
        return True
    return False


# 1. short APK path: old root-only symlink -> app-created symlink
n = sum(rw(p, lambda s: s.replace('"/data/local/tmp/td.apk"', '"%s"' % link)) for p in files)
already = sum(('"%s"' % link) in open(p, encoding="utf-8").read() for p in files)
print("1. short APK path set to %s in %d file(s)" % (link, max(n, already)))
if n == 0 and already == 0:
    problems.append("short-path patch not found: is the input really the fixed build?")

# 2. start LocalHub at the top of MainActivity.onCreate
main = [p for p in files if p.replace(os.sep, "/").endswith("/com/com2us/towerdefense/MainActivity.smali")]
if not main:
    problems.append("MainActivity.smali not found")
else:
    p = main[0]
    with open(p, encoding="utf-8") as f:
        L = f.read().split("\n")
    if any(HOOK in l for l in L):
        print("2. LocalHub hook already present")
    else:
        try:
            i = next(k for k, l in enumerate(L)
                     if l.startswith(".method") and " onCreate(Landroid/os/Bundle;)V" in l)
            j = i
            while not re.match(r"\s*\.(locals|registers)\b", L[j]):
                j += 1
            L[j + 1:j + 1] = ["", "    invoke-static/range {p0 .. p0}, " + HOOK, ""]
            with open(p, "w", encoding="utf-8") as f:
                f.write("\n".join(L))
            print("2. LocalHub hook added to MainActivity.onCreate")
        except StopIteration:
            problems.append("MainActivity.onCreate not found")

# 3. hub address: host machine alias -> the phone itself
count = 0
for p in files:
    with open(p, encoding="utf-8") as f:
        c = f.read().count("10.0.2.2")
    if c:
        count += c
        rw(p, lambda s: s.replace("10.0.2.2", "127.0.0.1"))
print("3. hub address 10.0.2.2 -> 127.0.0.1: %d occurrence(s)" % count)
if count == 0:
    problems.append("no 10.0.2.2 found (hub may already point elsewhere)")

# 4. dead td.com2us.net -> built-in server (answers instantly instead of a 2-minute stall)
count = 0
for p in files:
    with open(p, encoding="utf-8") as f:
        c = f.read().count("td.com2us.net")
    if c:
        count += c
        rw(p, lambda s: s.replace("https://td.com2us.net", "http://127.0.0.1:8080")
                          .replace("http://td.com2us.net", "http://127.0.0.1:8080"))
left = sum(open(p, encoding="utf-8").read().count("td.com2us.net") for p in files)
print("4. td.com2us.net found %d time(s); %d left unpatched" % (count, left))
if count == 0:
    print("   (not in Java code: the URL may come from libgame.so; the game still works,"
          " that request just times out)")

if problems:
    print("\nPROBLEMS:")
    for x in problems:
        print("  - " + x)
    sys.exit(1)
print("\nall smali patches applied")
