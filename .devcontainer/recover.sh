#!/usr/bin/env bash
# Recovery (postStart): pushes any built APK + build log to armv7-apk2.
# Runs after postCreate on creation and on every later codespace start.
set -u
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" || exit 0
LOG="$HOME/easybrowser-build.log"
echo "recover: $(date -u)" >> "$HOME/recover.log"
if [ -f "$LOG" ]; then cp -f "$LOG" build.log.txt; fi
APK=$(find app/build/outputs/apk -name '*.apk' 2>/dev/null | head -1)
if [ -n "$APK" ]; then cp -f "$APK" EasyBrowser-2.7.2-armv7a.apk; fi
# Back up deliverables outside the repo before switching branches
# (git rm below would delete tracked copies from the working tree).
if [ -f EasyBrowser-2.7.2-armv7a.apk ]; then cp -f EasyBrowser-2.7.2-armv7a.apk "$HOME/recovered.apk"; fi
if [ -f build.log.txt ]; then cp -f build.log.txt "$HOME/recovered.log"; fi
git config user.name "donald-trumpet" 2>/dev/null || true
git config user.email "84507470+donald-trumpet@users.noreply.github.com" 2>/dev/null || true
git branch -D armv7-apk2 2>/dev/null || true
git checkout --orphan armv7-apk2 2>/dev/null || exit 0
 echo "recover: on branch $(git branch --show-current)" >> "$HOME/recover.log" 2>/dev/null || true
git rm -rf . >/dev/null 2>&1 || true
if [ -f "$HOME/recovered.apk" ]; then cp -f "$HOME/recovered.apk" EasyBrowser-2.7.2-armv7a.apk; git add -f EasyBrowser-2.7.2-armv7a.apk; fi
if [ -f "$HOME/recovered.log" ]; then cp -f "$HOME/recovered.log" build.log.txt; git add -f build.log.txt; fi
git commit -m "armeabi-v7a APK recovered at codespace start (build log included)" >/dev/null 2>&1 || true
git push -f origin armv7-apk2 >> "$HOME/recover.log" 2>&1 || true
echo "recover done" >> "$HOME/recover.log"
exit 0
