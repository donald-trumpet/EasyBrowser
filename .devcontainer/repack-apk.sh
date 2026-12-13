#!/usr/bin/env bash
# Runs inside GitHub Codespace (postStart). Downloads the v6 APK from the
# fork Release, repacks it deflating lib/*.so (AGP 9 stores them raw),
# re-signs with a keystore kept only in this codespace home, and uploads
# the smaller APK as a new Release asset. Idempotent across restarts:
# a published-done marker in $HOME skips re-runs.
set -u
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
LOG="$HOME/repack.log"
exec > >(tee -a "$LOG") 2>&1
echo "=== repack $(date -u) ==="
if [ -f "$HOME/published-done" ]; then echo "already published, nothing to do"; exit 0; fi
if [ ! -f app/build.gradle ]; then
  echo "sources missing; restoring"
  git checkout -f armv7-smallest 2>/dev/null || git checkout -f -b armv7-smallest origin/armv7-smallest
fi

# System Java in the universal image is JDK 21; derive JAVA_HOME safely.
if command -v java >/dev/null 2>&1; then
  JH=$(dirname $(dirname $(readlink -f $(which java))))
  if [ -d "$JH/bin" ]; then export JAVA_HOME="$JH"; export PATH="$JAVA_HOME/bin:$PATH"; fi
fi
echo "JAVA_HOME=${JAVA_HOME:-unset}"
java -version

# Download the v6 APK from the fork Release
curl -sL -o /tmp/in.apk https://github.com/donald-trumpet/EasyBrowser/releases/download/armv7-2.7.2-202612131727/EasyBrowser-2.7.2-armv7a.apk
ls -lh /tmp/in.apk
sha256sum /tmp/in.apk

# Repack: deflate lib/*.so, keep stored entries 4-byte aligned
python3 .devcontainer/repack.py /tmp/in.apk /tmp/repacked.apk
ls -lh /tmp/repacked.apk

# Android build-tools (apksigner) via sdkmanager
export ANDROID_HOME="$HOME/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
mkdir -p "$ANDROID_HOME/cmdline-tools" "$ANDROID_HOME/dl"
if [ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]; then
  curl -sL -o "$ANDROID_HOME/dl/cmdtools.zip" https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip
  unzip -oq "$ANDROID_HOME/dl/cmdtools.zip" -d "$ANDROID_HOME/cmdline-tools"
  rm -rf "$ANDROID_HOME/cmdline-tools/latest"
  mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
fi
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
yes | sdkmanager --licenses >/dev/null 2>&1 || true
sdkmanager "build-tools;36.0.0"

# Signing key kept only in this codespace home (never committed)
KS="$HOME/easybrowser-repacked-release.jks"
KSP="easybrowser-armv7"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -alias release -keyalg RSA -keysize 2048 -validity 10000 -storepass "$KSP" -keypass "$KSP" -dname "CN=EasyBrowser"
fi
APKSIGNER="$ANDROID_HOME/build-tools/36.0.0/apksigner"
"$APKSIGNER" sign --ks "$KS" --ks-pass pass:$KSP --key-pass pass:$KSP --out /tmp/final.apk /tmp/repacked.apk
"$APKSIGNER" verify --verbose /tmp/final.apk
ls -lh /tmp/final.apk
cp /tmp/final.apk EasyBrowser-2.7.2-armv7a.apk
cp -f "$LOG" build.log.txt || true

# Upload final APK + log as Release assets using codespace git credentials
git config user.name "donald-trumpet"
git config user.email "84507470+donald-trumpet@users.noreply.github.com"
TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
if [ -n "$TOKEN" ]; then
  TAG="armv7-repacked-$(date +%Y%m%d%H%M)"
  cat > /tmp/rel.json <<JSONEOF
{"tag_name":"$TAG","name":"EasyBrowser 2.7.2 armeabi-v7a smallest (repacked)","body":"Smallest signed armeabi-v7a release APK: codespace-built, .so deflated in APK. Built in GitHub Codespace (armv7-smallest branch).","prerelease":true}
JSONEOF
  REL=$(curl -s -X POST -H "Authorization: token $TOKEN" -H "Accept: application/vnd.github+json" https://api.github.com/repos/donald-trumpet/EasyBrowser/releases --data @/tmp/rel.json)
  echo "release create: $REL" | head -c 400; echo
  UPLOAD=$(echo "$REL" | grep -o 'https://uploads.github.com[^"]*' | head -1 | sed 's/{.*$//')
  if [ -n "$UPLOAD" ]; then
    echo "uploading APK asset..."
    RESP=$(curl -s -X POST -H "Authorization: token $TOKEN" -H "Content-Type: application/vnd.android.package-archive" --data-binary @/tmp/final.apk "$UPLOAD?name=EasyBrowser-2.7.2-armv7a.apk")
    echo "$RESP" | head -c 400; echo
    if echo "$RESP" | grep -q browser_download_url; then
      touch "$HOME/published-done"
      echo "APK asset uploaded; marker written"
    fi
    echo "uploading log asset..."
    curl -s -X POST -H "Authorization: token $TOKEN" -H "Content-Type: text/plain" --data-binary @build.log.txt "$UPLOAD?name=build.log.txt" | head -c 400; echo
  else
    echo "release upload failed: no upload url"
  fi
else
  echo "release upload skipped: TOKEN empty"
fi

# Log-only branch push last (orphan surgery; sources recoverable via the
# restore guard at the top of this script on the next start).
cp -f "$LOG" build.log.txt || true
git branch -D armv7-apk 2>/dev/null || true
git checkout --orphan armv7-apk
echo "publish: on branch $(git branch --show-current)"
git rm -rf . >/dev/null 2>&1 || true
git add -f build.log.txt
git commit -m "armeabi-v7a repack build log (APK uploaded as Release asset)" || true
git push -f origin armv7-apk
echo "=== DONE repack ==="
