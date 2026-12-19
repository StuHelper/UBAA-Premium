#!/usr/bin/env bash
# 在独立的临时模拟器上验证交给用户的 APK。只调用系统安装器，不启动应用或访问学校。
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  echo '安装检查只允许在 GitHub 托管 runner 的临时模拟器中执行，避免操作本机设备。' >&2
  exit 2
fi
apk=${1:?需要签名 APK}
build=${2:?需要 Android 构建号}
[[ -f "$apk" && "$build" =~ ^[0-9]+$ ]]
package=cn.edu.ubaa.premium
previous="$RUNNER_TEMP/previous.apk"
# shellcheck source=../tools/versions.env
source "$(dirname "${BASH_SOURCE[0]}")/../tools/versions.env"
tools="$ANDROID_HOME/cmdline-tools"
api=${ANDROID_TEST_API:?需要 Android 系统镜像版本}
image="system-images;android-$api;google_apis;x86_64"
export ANDROID_AVD_HOME="$RUNNER_TEMP/premium-avd"
mkdir -p "$ANDROID_AVD_HOME"
# Ubuntu 24.04 预装的旧版 avdmanager 会把 37.0 这类镜像的目标写成 android-0。
"$tools/latest/bin/sdkmanager" --install 'platform-tools' 'emulator' "$image" "cmdline-tools;$ANDROID_CMDLINE_TOOLS"
echo no | "$tools/$ANDROID_CMDLINE_TOOLS/bin/avdmanager" create avd -n premium -k "$image" --force
if ! grep -Fx "target=android-$api" "$ANDROID_AVD_HOME/premium.ini"; then
  echo "模拟器目标与 android-$api 不符，无法执行安装检查" >&2
  exit 1
fi
adb=("$ANDROID_HOME/platform-tools/adb" -s emulator-5554)
"$ANDROID_HOME/emulator/emulator" -avd premium -port 5554 -accel on -no-snapshot \
  -no-window -no-audio -no-boot-anim -gpu swiftshader -no-metrics > "$RUNNER_TEMP/emulator.log" 2>&1 &
emulator_pid=$!
trap 'kill "$emulator_pid" 2>/dev/null || true' EXIT
for ((attempt=0; attempt<150; attempt++)); do
  if ! kill -0 "$emulator_pid" 2>/dev/null; then
    tail -n 30 "$RUNNER_TEMP/emulator.log" >&2
    exit 1
  fi
  if [[ "$("${adb[@]}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then
    break
  fi
  sleep 2
done
if ((attempt == 150)); then
  echo "Android $api 模拟器启动超时，尚未安装 APK" >&2
  tail -n 30 "$RUNNER_TEMP/emulator.log" >&2
  exit 1
fi
# 镜像版本可能含次版本号（如 37.0），系统属性只报告主 API。核对 ARM 支持后再安装。
sdk=$("${adb[@]}" shell getprop ro.build.version.sdk | tr -d '\r')
abis=$("${adb[@]}" shell getprop ro.product.cpu.abilist | tr -d '\r')
echo "模拟器 API 为 $sdk，支持的 ABI 为 $abis"
[[ "$sdk" == "${api%%.*}" ]]
[[ ",$abis," == *,arm64-v8a,* ]]

check_installed_version() {
  local details
  details=$("${adb[@]}" shell dumpsys package "$package")
  grep -F "versionCode=$build " <<< "$details"
  grep -F 'primaryCpuAbi=arm64-v8a' <<< "$details"
}

echo '首次安装签名 APK'
"${adb[@]}" install --no-streaming "$apk"
check_installed_version
if [[ -f "$previous" ]]; then
  # 只清理本次模拟器里刚装上的测试副本，再从用户拿到的上一版原件升级。
  "${adb[@]}" uninstall "$package"
  "${adb[@]}" install --no-streaming "$previous"
  "${adb[@]}" shell pm path "$package"
  echo '保留应用数据覆盖安装新版 APK'
  "${adb[@]}" install --no-streaming -r "$apk"
  check_installed_version
fi
