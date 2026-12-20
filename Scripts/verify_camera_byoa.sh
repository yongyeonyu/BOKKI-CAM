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
    dependencies: [.package(url: "https://github.com/yongyeonyu/bokki-byoa-swift.git", revision: "fe08c2fc8e790b39c65397a39771f3d3676061f7")],
    targets: [.executableTarget(name: "CAMCheck", dependencies: [.product(name: "BOKKIBYOA", package: "bokki-byoa-swift")], path: "Sources")])
EOF
lockf -k /tmp/bokki-build.lock swift run --package-path "$TMPDIR" --jobs 1 CAMCheck
