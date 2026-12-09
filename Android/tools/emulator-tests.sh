#!/usr/bin/env bash
set -euo pipefail
collect_review() {
  mkdir -p app/build/review
  adb pull /sdcard/Android/data/cn.juanye.pageflow/files/ app/build/review/ || true
}
trap collect_review EXIT
./gradlew connectedDebugAndroidTest --console=plain
