#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# This Mini has a stale private PackageDescription interface alongside Swift 6.1's
# current public interface. Use a project-local copy; never modify the system SDK.
runtime="$(xcode-select -p)/usr/lib/swift/pm"
support="$PWD/.build/toolchain-support"
if grep -q 'public enum SwiftVersion' "$runtime/ManifestAPI/PackageDescription.swiftmodule/arm64-apple-macos.private.swiftinterface" 2>/dev/null && grep -q 'public enum SwiftLanguageMode' "$runtime/ManifestAPI/PackageDescription.swiftmodule/arm64-apple-macos.swiftinterface"; then
    mkdir -p "$support/ManifestAPI"
    cp "$runtime/ManifestAPI/libPackageDescription.dylib" "$support/ManifestAPI/"
    for module in PackageDescription CompilerPluginSupport; do
        mkdir -p "$support/ManifestAPI/$module.swiftmodule"
        for file in "$runtime/ManifestAPI/$module.swiftmodule/"*; do
            case "$file" in *.private.swiftinterface) continue ;; esac
            cp "$file" "$support/ManifestAPI/$module.swiftmodule/"
        done
    done
    export SWIFTPM_CUSTOM_LIBS_DIR="$support"
fi
if [ -f "$(xcode-select -p)/usr/include/swift/module.modulemap" ] && [ -f "$(xcode-select -p)/usr/include/swift/bridging.modulemap" ]; then
    mkdir -p "$support"
    printf '// Duplicate legacy module map hidden only for this build.\n' > "$support/empty.modulemap"
    python3 - "$support" "$(xcode-select -p)" <<'PY'
import json,sys,pathlib
root=pathlib.Path(sys.argv[1])
(root/'overlay.json').write_text(json.dumps({'version':0,'roots':[{'type':'file','name':sys.argv[2]+'/usr/include/swift/module.modulemap','external-contents':str(root/'empty.modulemap')}]}))
PY
    exec swift "$@" -Xswiftc -vfsoverlay -Xswiftc "$support/overlay.json" -Xcc -ivfsoverlay -Xcc "$support/overlay.json"
fi
exec swift "$@"
