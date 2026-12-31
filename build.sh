#!/usr/bin/env bash
# 本地一键编译：./build.sh [linux|android|ios|all]（默认 all）
# 产物输出到 dist/：
#   FlutterFileManager-linux-x64.tar.gz     解压后运行 FlutterFileManager-linux-x64/flutter_filemanager
#   FlutterFileManager-android-arm64.apk    adb install -r 安装（覆盖升级）
#   FlutterFileManager-ios-unsigned.ipa     macOS 上构建的未签名 ipa
set -euo pipefail

TARGET="${1:-all}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
mkdir -p "$DIST"

build_linux() {
  (cd "$ROOT" && flutter build linux --release --no-tree-shake-icons)
  tar -czf "$DIST/FlutterFileManager-linux-x64.tar.gz" \
    -C "$ROOT/build/linux/x64/release" \
    --transform 's,^bundle,FlutterFileManager-linux-x64,' bundle
  echo "✔ Linux 完成: $DIST/FlutterFileManager-linux-x64.tar.gz"
}

build_android() {
  (cd "$ROOT" && flutter build apk --release \
    --target-platform android-arm64 --no-tree-shake-icons)
  cp "$ROOT/build/app/outputs/flutter-apk/app-release.apk" \
    "$DIST/FlutterFileManager-android-arm64.apk"
  echo "✔ Android 完成: $DIST/FlutterFileManager-android-arm64.apk"
}

build_ios() {
  if [ "$(uname -s)" != "Darwin" ]; then
    echo "iOS 需要在 macOS 上构建"
    exit 1
  fi
  (cd "$ROOT" && flutter build ios --release --no-codesign \
    --no-tree-shake-icons)
  rm -rf "$ROOT/build/ios/Payload"
  mkdir -p "$ROOT/build/ios/Payload"
  cp -r "$ROOT/build/ios/iphoneos/Runner.app" "$ROOT/build/ios/Payload/"
  rm -f "$DIST/FlutterFileManager-ios-unsigned.ipa"
  (cd "$ROOT/build/ios" && zip -qry \
    "$DIST/FlutterFileManager-ios-unsigned.ipa" Payload)
  echo "✔ iOS 完成: $DIST/FlutterFileManager-ios-unsigned.ipa"
}

case "$TARGET" in
  linux) build_linux ;;
  android) build_android ;;
  ios) build_ios ;;
  all)
    build_linux
    build_android
    if [ "$(uname -s)" = "Darwin" ]; then
      build_ios
    fi
    ;;
  *) echo "用法: ./build.sh [linux|android|ios|all]"; exit 1 ;;
esac
