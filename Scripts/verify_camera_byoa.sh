#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
root=/Volumes/BOKKICamWork/tmp
test -d "$root"
export TMPDIR="$(mktemp -d "$root/byoa-check.XXXXXX")"
trap 'trash "$TMPDIR"' EXIT
mkdir "$TMPDIR/Sources"
cp ShotGuide/CameraBYOA.swift Scripts/verify_camera_byoa.swift "$TMPDIR/Sources/"
cat > "$TMPDIR/Package.swift" <<EOF
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "CAMCheck", platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/yongyeonyu/bokki-byoa-swift.git", revision: "7e39d4d2a1ab7150f10613b46e47fa7ef4755a0b")],
    targets: [.executableTarget(name: "CAMCheck", dependencies: [.product(name: "BOKKIBYOA", package: "bokki-byoa-swift")], path: "Sources")])
EOF
lockf -k /tmp/bokki-build.lock swift run --package-path "$TMPDIR" --jobs 1 CAMCheck
