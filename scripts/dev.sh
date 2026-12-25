#!/usr/bin/env bash
# Builds and tests without SwiftPM. The Command Line Tools ship a PackageDescription
# whose interface and dylib disagree, which makes any manifest fail to compile.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/.build/dev"
DEV="$(xcode-select -p)"
FRAMEWORKS="$DEV/Library/Developer/Frameworks"
INTEROP="$DEV/Library/Developer/usr/lib"
PLUGIN="$DEV/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"

# A product is rebuilt when its key changed: a hash of its sources, of the keys of the modules it
# links against, of the compiler and of this script. Content, not dates, so that a branch switch
# that comes back to the same sources rebuilds nothing. FORCE=1, or `dev.sh clean`, rebuilds all.
built_now=" "

# The hash of the Swift files of these folders of the repository, their names included.
hash_files() {
    (cd "$ROOT" && for dir in "$@"; do shasum -a 256 "$dir"/*.swift; done) | shasum -a 256 | cut -c1-64
}

base_key() {
    if [ -z "${BASE_KEY:-}" ]; then
        BASE_KEY="$({ swiftc --version 2>&1; cat "${BASH_SOURCE[0]}"; } | shasum -a 256 | cut -c1-64)"
    fi
    echo "$BASE_KEY"
}

# fresh <product> <key>: the product exists and was built from this key, now or in a run before.
fresh() {
    case "$built_now" in *" $1 "*) return 0 ;; esac
    [ -z "${FORCE:-}" ] && [ -f "$BUILD/$1.key" ] && [ "$(cat "$BUILD/$1.key")" = "$2" ] || return 1
    built_now="$built_now$1 "
}

stale() { rm -f "$BUILD/$1.key"; }

built() {
    printf '%s\n' "$2" > "$BUILD/$1.key"
    built_now="$built_now$1 "
}

core_key() { echo "$(base_key) $(hash_files Sources/SillageCore)" | shasum -a 256 | cut -c1-64; }
render_key() { echo "$(core_key) $(hash_files Sources/SillageRender)" | shasum -a 256 | cut -c1-64; }
cli_key() { echo "$(render_key) $(hash_files Sources/sillage-render)" | shasum -a 256 | cut -c1-64; }
tests_key() {
    echo "$(render_key) $(hash_files Tests/SillageCoreTests Tests/SillageRenderTests)" \
        | shasum -a 256 | cut -c1-64
}
ICON="$ROOT/Sources/SillageApp/Resources/AppIcon.icns"
APPS="$HOME/Applications"

app_key() {
    echo "$(cli_key) $(hash_files Sources/SillageApp) $(shasum -a 256 "$ICON") $ROOT" \
        | shasum -a 256 | cut -c1-64
}

build_core() {
    mkdir -p "$BUILD"
    local key
    key="$(core_key)"
    fresh core "$key" && [ -f "$BUILD/libSillageCore.dylib" ] && return
    stale core
    swiftc -O -emit-library -emit-module -enable-testing \
        -module-name SillageCore "$ROOT"/Sources/SillageCore/*.swift \
        -emit-module-path "$BUILD/SillageCore.swiftmodule" \
        -o "$BUILD/libSillageCore.dylib"
    built core "$key"
}

build_render() {
    build_core
    printf '%s\n' "$ROOT" > "$BUILD/sillage-root"
    local key
    key="$(render_key)"
    if ! { fresh render "$key" && [ -f "$BUILD/libSillageRender.dylib" ]; }; then
        stale render
        swiftc -O -emit-library -emit-module -enable-testing \
            -module-name SillageRender -I "$BUILD" -L "$BUILD" -lSillageCore \
            "$ROOT"/Sources/SillageRender/*.swift \
            -emit-module-path "$BUILD/SillageRender.swiftmodule" \
            -o "$BUILD/libSillageRender.dylib"
        built render "$key"
    fi
    key="$(cli_key)"
    fresh cli "$key" && [ -f "$BUILD/sillage-render" ] && return
    stale cli
    swiftc -O -I "$BUILD" -L "$BUILD" -lSillageCore -lSillageRender \
        "$ROOT"/Sources/sillage-render/*.swift -o "$BUILD/sillage-render"
    built cli "$key"
}

run_tests() {
    local key
    key="$(tests_key)"
    if ! { fresh tests "$key" && [ -f "$BUILD/tests" ]; }; then
        stale tests
        build_tests
        built tests "$key"
    fi
    DYLD_LIBRARY_PATH="$BUILD:$INTEROP" DYLD_FRAMEWORK_PATH="$FRAMEWORKS" "$BUILD/tests" "$@"
}

build_tests() {
    cat > "$BUILD/runner.swift" <<'SWIFT'
import Foundation
import Testing

@main struct Runner {
    static func main() async { exit(await __swiftPMEntryPoint() as CInt) }
}
SWIFT
    swiftc -O -I "$BUILD" -L "$BUILD" -lSillageCore -lSillageRender \
        -F "$FRAMEWORKS" -framework Testing \
        -load-plugin-library "$PLUGIN" -parse-as-library \
        "$ROOT"/Tests/SillageCoreTests/*.swift "$ROOT"/Tests/SillageRenderTests/*.swift \
        "$BUILD/runner.swift" \
        -o "$BUILD/tests"
}

# The macOS SDK declares @State as a macro as well as a property wrapper, and the Command Line
# Tools lack the SwiftUIMacros plugin that expands it. A typealias is only ever the wrapper, so
# the app is compiled, and typechecked by `strict`, from a copy of its sources that names the
# wrapper through one. Prints the folder of the copy.
app_sources() {
    local src="$BUILD/app-src"
    rm -rf "$src" && mkdir -p "$src"
    for f in "$ROOT"/Sources/SillageApp/*.swift; do
        sed -E 's/@State([^A-Za-z]|$)/@PlainState\1/g' "$f" > "$src/$(basename "$f")"
    done
    printf 'import SwiftUI\ntypealias PlainState<Value> = SwiftUI.State<Value>\n' > "$src/PlainState.swift"
    echo "$src"
}

build_app() {
    build_render
    local app="$BUILD/Sillage.app" key
    key="$(app_key)"
    if fresh app "$key" && [ -x "$app/Contents/MacOS/Sillage" ]; then
        echo "$app"
        return
    fi
    stale app
    local src
    src="$(app_sources)"
    swiftc -O -I "$BUILD" -L "$BUILD" -lSillageCore -lSillageRender -parse-as-library \
        -Xlinker -rpath -Xlinker @executable_path \
        "$src"/*.swift -o "$BUILD/Sillage"

    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$ICON" "$app/Contents/Resources/AppIcon.icns"
    printf '%s\n' "$key" > "$app/Contents/Resources/build-key"
    cp "$BUILD/Sillage" "$app/Contents/MacOS/Sillage"
    # The queue's runner, which the app starts in a session of its own.
    cp "$BUILD/sillage-render" "$app/Contents/MacOS/sillage-render"
    cp "$BUILD/sillage-root" "$app/Contents/Resources/sillage-root"
    cp "$BUILD"/libSillage*.dylib "$app/Contents/MacOS/"
    # Every reference has to be rewritten, including the ones between the copied dylibs,
    # or dyld loads both the bundled copy and the one left in the build directory.
    for lib in SillageCore SillageRender; do
        install_name_tool -id "@rpath/lib$lib.dylib" "$app/Contents/MacOS/lib$lib.dylib" 2>/dev/null
    done
    for binary in Sillage sillage-render libSillageCore.dylib libSillageRender.dylib; do
        for lib in SillageCore SillageRender; do
            install_name_tool -change "$BUILD/lib$lib.dylib" "@rpath/lib$lib.dylib" \
                "$app/Contents/MacOS/$binary" 2>/dev/null
        done
        install_name_tool -add_rpath "@loader_path" "$app/Contents/MacOS/$binary" 2>/dev/null
    done
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string></array>
    <key>CFBundleExecutable</key><string>Sillage</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>dev.pierregc.sillage</string>
    <key>CFBundleName</key><string>Sillage</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>SillageRoot</key><string>$ROOT</string>
</dict>
</plist>
PLIST
    codesign --force --sign - "$app" >/dev/null
    built app "$key"
    echo "$app"
}

# A copy in ~/Applications, where the Dock can keep it and `dev.sh clean` does not reach it,
# replaced only when the build changed. It reads the checkout that installed it last.
install_app() {
    build_app >/dev/null
    local dest="$APPS/Sillage.app" tmp
    cmp -s "$BUILD/Sillage.app/Contents/Resources/build-key" "$dest/Contents/Resources/build-key" \
        && return
    mkdir -p "$APPS"
    tmp="$(mktemp -d "$APPS/.sillage.XXXXXX")"
    ditto "$BUILD/Sillage.app" "$tmp/Sillage.app"
    rm -rf "$dest"
    mv "$tmp/Sillage.app" "$dest"
    rmdir "$tmp"
    echo "installed $dest"
}

link_command() {
    local bin="$HOME/.local/bin"
    mkdir -p "$bin"
    ln -sf "$ROOT/scripts/sillage" "$bin/sillage"
    echo "linked $bin/sillage"
    case ":$PATH:" in
        *":$bin:"*) ;;
        *) echo "add it to the PATH: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" ;;
    esac
}

open_app() {
    install_app
    if [ $# -gt 0 ]; then
        open -a "$APPS/Sillage.app" --args "$@"
    else
        open "$APPS/Sillage.app"
    fi
}

# The package turns strict concurrency on and plain `swiftc` does not, which is how a
# `static var` on an enum compiles here and fails to build a package. SwiftPM cannot run on
# this machine at all — the Command Line Tools ship a PackageDescription whose interface and
# dylib disagree, and there is no Xcode.app to point `xcode-select` at — so the setting is
# applied by hand, one module at a time. This is the check that used to belong to CI, and the
# one that broke three pushes in a row when nothing was watching for it.
strict_concurrency() {
    build_render
    swiftc -typecheck -strict-concurrency=complete -swift-version 6 \
        "$ROOT"/Sources/SillageCore/*.swift
    swiftc -typecheck -strict-concurrency=complete -swift-version 6 \
        -I "$BUILD" -L "$BUILD" -lSillageCore \
        "$ROOT"/Sources/SillageRender/*.swift
    swiftc -typecheck -strict-concurrency=complete -swift-version 6 \
        -I "$BUILD" -L "$BUILD" -lSillageCore -lSillageRender -parse-as-library \
        "$(app_sources)"/*.swift
}

# The CUDA engine's Swift (#273) typechecks here against the C API's header, plain C: its
# library is built and its tests run on Linux (scripts/linux.sh). A pass the CUDA side does not
# handle, or a change of the C API it does not follow, fails here.
cuda_swift() {
    build_render
    local includes=(-I "$BUILD" -I "$ROOT/cuda/include")
    swiftc -emit-module -enable-testing -module-name SillageCUDA "${includes[@]}" \
        "$ROOT"/Sources/SillageCUDA/*.swift -emit-module-path "$BUILD/SillageCUDA.swiftmodule"
    swiftc -typecheck -strict-concurrency=complete -swift-version 6 -module-name SillageCUDA \
        "${includes[@]}" "$ROOT"/Sources/SillageCUDA/*.swift
    swiftc -typecheck -strict-concurrency=complete -swift-version 6 -module-name sillage_cuda \
        "${includes[@]}" "$ROOT"/Sources/sillage-cuda/main.swift
    swiftc -typecheck "${includes[@]}" -F "$FRAMEWORKS" -load-plugin-library "$PLUGIN" \
        -parse-as-library "$ROOT"/Tests/SillageCUDATests/*.swift
}

# Everything CI used to run, in one command, and now the only gate there is. Run it before
# every commit.
check() {
    echo "== format"
    swift format lint --recursive --strict "$ROOT/Sources" "$ROOT/Tests"
    echo "== kernels"
    "$ROOT/scripts/kernel-check.sh"
    echo "== tools"
    "$ROOT/tools/build.sh" test
    echo "== strict concurrency"
    strict_concurrency
    echo "== cuda swift"
    cuda_swift
    echo "== app"
    build_app >/dev/null
    echo "== tests"
    run_tests
}

case "${1:-check}" in
    build)  build_render ;;
    clean)  rm -rf "$BUILD" ;;
    lint)   swift format lint --recursive --strict "$ROOT/Sources" "$ROOT/Tests" ;;
    strict) strict_concurrency ;;
    kernels) "$ROOT/scripts/kernel-check.sh" ;;
    cuda)   cuda_swift ;;
    check)  check ;;
    test)   shift || true; build_render; run_tests "$@" ;;
    app)    build_app ;;
    install) install_app; link_command ;;
    open)   shift || true; open_app "$@" ;;
    fixtures)
            build_render
            DYLD_LIBRARY_PATH="$BUILD" "$BUILD/sillage-render" fixtures "$ROOT/Tests/Fixtures/engines"
            DYLD_LIBRARY_PATH="$BUILD" "$BUILD/sillage-render" hole-fixtures "$ROOT/Tests/Fixtures/hole" ;;
    render) shift || true; build_render
            DYLD_LIBRARY_PATH="$BUILD" "$BUILD/sillage-render" "$@" ;;
    explore|hires|look|export|palettes|probe-disk)
            build_render
            DYLD_LIBRARY_PATH="$BUILD" "$BUILD/sillage-render" "$@" ;;
    *)      echo "usage: ${BASH_SOURCE[0]} [check|build|clean|test|lint|strict|kernels|cuda|render|app|install|open|fixtures]" >&2
            echo "       ${BASH_SOURCE[0]} explore|hires|look|export|palettes <scene folder> [options]" >&2
            echo "       ${BASH_SOURCE[0]} probe-disk <scene.json | scene folder> <galaxy> [options]" >&2
            exit 2 ;;
esac
