#!/usr/bin/env bash
# Explicit final Apple toolchain, shared by all Apple build/verification jobs.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$root/toolchain.env"
xcode_path="/Applications/Xcode_${XCODE_VERSION}.app/Contents/Developer"
if [[ ! -d "$xcode_path" ]]; then
  xcode_app="$(python3 -c '
import glob, os, re
apps = []
for p in glob.glob("/Applications/Xcode*.app"):
    if not os.path.isdir(os.path.join(p, "Contents", "Developer")):
        continue
    m = re.fullmatch(r"Xcode_([0-9]+(?:\.[0-9]+)*)\.app", os.path.basename(p))
    if m:
        apps.append((tuple(int(x) for x in m.group(1).split(".")), p))
if apps:
    print(max(apps)[1])
elif os.path.isdir("/Applications/Xcode.app/Contents/Developer"):
    print("/Applications/Xcode.app")
')"
  if [[ -z "$xcode_app" ]]; then
    echo "No Xcode installation found in /Applications" >&2
    exit 1
  fi
  xcode_path="$xcode_app/Contents/Developer"
  echo "Using fallback Xcode on this runner: $xcode_path"
fi
sudo xcode-select --switch "$xcode_path"
xcode_version="$(xcodebuild -version)"
if [[ "$(python3 --version)" != "Python $PYTHON_VERSION" ]]; then
  echo "Python does not match toolchain.env" >&2
  exit 1
fi
echo "$xcode_version"
swift --version
echo "CocoaPods $(pod --version 2>/dev/null || echo unavailable)"
python3 --version
