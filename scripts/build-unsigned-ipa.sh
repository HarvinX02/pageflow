#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
project_dir="$(cd -- "$script_dir/.." && pwd -P)"
project_file="$project_dir/PageFlow.xcodeproj"
output_dir="${1:-$project_dir/dist}"

if [[ ! -d "$project_file" ]]; then
  printf 'Xcode project not found: %s\n' "$project_file" >&2
  exit 1
fi

command -v xcodebuild >/dev/null || { printf 'xcodebuild is required.\n' >&2; exit 1; }
command -v ditto >/dev/null || { printf 'ditto is required.\n' >&2; exit 1; }

mkdir -p -- "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd -P)"
build_log="$output_dir/xcodebuild.log"
temp_base="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
work_dir="$(mktemp -d "$temp_base/pageflow-unsigned.XXXXXX")"
trap 'rm -rf -- "$work_dir"' EXIT

set +e
xcodebuild \
  -project "$project_file" \
  -scheme PageFlow \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$work_dir/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY= \
  build 2>&1 | tee "$build_log"
build_status=${PIPESTATUS[0]}
set -e

if (( build_status != 0 )); then
  printf 'Xcode build failed with exit code %s. Full log: %s\n' "$build_status" "$build_log" >&2
  exit "$build_status"
fi

products_dir="$work_dir/DerivedData/Build/Products/Release-iphoneos"
shopt -s nullglob
apps=("$products_dir"/*.app)
if (( ${#apps[@]} != 1 )); then
  printf 'Expected one .app in %s; found %s.\n' "$products_dir" "${#apps[@]}" >&2
  exit 1
fi

payload_dir="$work_dir/Payload"
mkdir -p -- "$payload_dir"
ditto "${apps[0]}" "$payload_dir/$(basename -- "${apps[0]}")"

ipa_path="$output_dir/PageFlow-unsigned.ipa"
ditto -c -k --sequesterRsrc --keepParent "$payload_dir" "$ipa_path"
if [[ ! -s "$ipa_path" ]]; then
  printf 'IPA was not created: %s\n' "$ipa_path" >&2
  exit 1
fi

printf 'Unsigned iPhone IPA: %s\n' "$ipa_path"
printf 'This IPA is a build artifact and cannot be installed on a standard iPhone without signing.\n'
