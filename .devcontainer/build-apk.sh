#!/usr/bin/env bash
# Runs inside GitHub Codespace (postCreate). Builds the smallest signed
# armeabi-v7a release APK and pushes it to the armv7-apk branch.
set -u
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
LOG="$HOME/easybrowser-build.log"
exec > >(tee -a "$LOG") 2>&1
echo "=== EasyBrowser armeabi-v7a build $(date -u) ==="
# Restart-proof: the codespace idle timeout (30 min) may kill this script
# mid-build. It re-runs on every start (postStartCommand) and resumes:
# SDK/Gradle caches and build outputs persist across shutdowns.
if [ -f "$HOME/published-done" ]; then echo "already published, nothing to do"; exit 0; fi
if [ ! -f app/build.gradle ]; then
  echo "sources missing (previous run died during publish); restoring"
  git checkout -f armv7-smallest 2>/dev/null || git checkout -f -b armv7-smallest origin/armv7-smallest
fi
uname -a
java -version 2>&1 | head -3 || true

# Pick a working JDK 17+ (universal image ships JDK 21; SDKMAN is a fallback)
JV=$(java -version 2>&1 | head -1)
case "$JV" in
  *21.*|*25.*|*17.*) echo "system java ok: $JV" ;;
  *)
    echo "system java not new enough ($JV); trying SDKMAN"
    for d in "$HOME/.sdkman" /usr/local/sdkman /opt/sdkman; do
      if [ -s "$d/bin/sdkman-init.sh" ]; then export SDKMAN_DIR="$d"; source "$d/bin/sdkman-init.sh"; break; fi
    done
    sdk install java 21-tem || sdk install java 17-tem || true
    ;;
esac
if [ -n "${SDKMAN_DIR:-}" ] && [ -d "$SDKMAN_DIR/candidates/java/current" ]; then
  export JAVA_HOME="$SDKMAN_DIR/candidates/java/current"
elif [ -d "$HOME/.sdkman/candidates/java/current" ]; then
  export JAVA_HOME="$HOME/.sdkman/candidates/java/current"
elif command -v java >/dev/null 2>&1; then
  JH=$(dirname $(dirname $(readlink -f $(which java))))
  if [ -d "$JH/bin" ]; then export JAVA_HOME="$JH"; fi
fi
if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME" ]; then
  export PATH="$JAVA_HOME/bin:$PATH"
else
  unset JAVA_HOME
fi
echo "JAVA_HOME=${JAVA_HOME:-unset}"
java -version

# Android SDK inside the codespace home
export ANDROID_HOME="$HOME/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
mkdir -p "$ANDROID_HOME/cmdline-tools" "$ANDROID_HOME/dl"
if [ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]; then
  curl -sL -o "$ANDROID_HOME/dl/cmdtools.zip" https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip
  unzip -oq "$ANDROID_HOME/dl/cmdtools.zip" -d "$ANDROID_HOME/cmdline-tools"
  rm -rf "$ANDROID_HOME/cmdline-tools/latest"
  mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
fi
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
yes | sdkmanager --licenses >/dev/null 2>&1 || true
sdkmanager "platforms;android-37" "build-tools;37.0.0" "platform-tools" || sdkmanager "platforms;android-37" "build-tools;36.0.0" "platform-tools"

printf 'sdk.dir=%s\n' "$ANDROID_HOME" > local.properties

# Release keystore kept only in this codespace home (never committed)
KS="$HOME/easybrowser-release.jks"
KSP="easybrowser-armv7"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -alias release -keyalg RSA -keysize 2048 -validity 10000 -storepass "$KSP" -keypass "$KSP" -dname "CN=EasyBrowser"
fi
cat > keystore.properties <<EOF
storeFile=$KS
storePassword=$KSP
keyAlias=release
keyPassword=$KSP
EOF

chmod +x gradlew
./gradlew :app:assembleModernRelease --stacktrace
BUILD_EXIT=$?
echo "GRADLE_EXIT=$BUILD_EXIT"
ls -lh app/build/outputs/apk/modern/release/ || true

APK=$(find app/build/outputs/apk/modern/release -name '*.apk' | head -1)
if [ -n "$APK" ]; then cp "$APK" EasyBrowser-2.7.2-armv7a.apk; fi
cp "$LOG" build.log.txt || true

# Publish: upload Release assets FIRST (before any branch surgery), then
# push the small build log to orphan branch armv7-apk for diagnosis.
# The APK (~95 MB) may exceed GitHub's 100 MB git push limit, hence Release.
# Delete any existing local armv7-apk first: checkout --orphan fails if a
# local branch of that name already exists (e.g. fetched from the remote).
git config user.name "donald-trumpet"
git config user.email "84507470+donald-trumpet@users.noreply.github.com"
cp -f "$LOG" build.log.txt || true
if [ -f EasyBrowser-2.7.2-armv7a.apk ]; then cp -f EasyBrowser-2.7.2-armv7a.apk "$HOME/EasyBrowser-2.7.2-armv7a.apk"; fi

TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
if [ -n "$TOKEN" ] && [ -f "$HOME/EasyBrowser-2.7.2-armv7a.apk" ]; then
  TAG="armv7-2.7.2-$(date +%Y%m%d%H%M)"
  cat > /tmp/rel.json <<JSONEOF
{"tag_name":"$TAG","name":"EasyBrowser 2.7.2 armeabi-v7a smallest","body":"Smallest signed armeabi-v7a release APK, built in GitHub Codespace (armv7-smallest branch).","prerelease":true}
JSONEOF
  REL=$(curl -s -X POST -H "Authorization: token $TOKEN" -H "Accept: application/vnd.github+json" https://api.github.com/repos/donald-trumpet/EasyBrowser/releases --data @/tmp/rel.json)
  echo "release create: $REL" | head -c 400; echo
  UPLOAD=$(echo "$REL" | grep -o 'https://uploads.github.com[^"]*' | head -1 | sed 's/{.*$//')
  if [ -n "$UPLOAD" ]; then
    echo "uploading APK asset..."
    RESP=$(curl -s -X POST -H "Authorization: token $TOKEN" -H "Content-Type: application/vnd.android.package-archive" --data-binary @"$HOME/EasyBrowser-2.7.2-armv7a.apk" "$UPLOAD?name=EasyBrowser-2.7.2-armv7a.apk")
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
  echo "release upload skipped: TOKEN empty or APK missing"
fi

# Log-only branch push last (orphan surgery; sources recoverable via the
# restore guard at the top of this script on the next start).
cp -f "$LOG" build.log.txt || true
git branch -D armv7-apk 2>/dev/null || true
git checkout --orphan armv7-apk
echo "publish: on branch $(git branch --show-current)"
git rm -rf . >/dev/null 2>&1 || true
git add -f build.log.txt
git commit -m "armeabi-v7a build log (APK uploaded as Release asset)" || true
git push -f origin armv7-apk
echo "=== DONE exit=$BUILD_EXIT ==="
