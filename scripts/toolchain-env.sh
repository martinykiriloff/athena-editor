#!/bin/sh
# toolchain-env.sh
# Athena — prints `export …` lines that repair a bare Command Line Tools
# toolchain for building Athena. The Makefile evals them before every swift
# command. Prints nothing when the toolchain is fine (Xcode, CI).
#
# Two repairs, each only when needed:
#
# 1. SDK. A newer SDK's SwiftUI can declare property wrappers such as @State
#    as macros implemented by the SwiftUIMacros compiler plugin, which ships
#    with Xcode but not with the Command Line Tools (seen with CLT's
#    MacOSX27.2.sdk). Every `@State` then fails to compile. When the default
#    SDK can't compile a one-line @State view, pick the newest installed SDK
#    that can, and export it as SDKROOT.
#
# 2. Metal. SwiftTerm compiles a Metal shader. The Command Line Tools find
#    `metal` in a system-mounted Metal toolchain; when that mount is gone,
#    attach the same toolchain image read-only under .build/ and put its
#    `metal` on PATH. `make clean` detaches it.

set -u

BUILD_DIR=${BUILD_DIR:-.build}
DEV=$(xcode-select -p 2>/dev/null) || exit 0

# ── 1. SDK ────────────────────────────────────────────────────────────────────

# Whether `sdk` compiles SwiftUI's @State with this toolchain.
sdk_compiles_state() {
    probe=$(mktemp -d "${TMPDIR:-/tmp}/athena-sdk-probe.XXXXXX") || return 1
    printf 'import SwiftUI\nstruct P: View { @State var x = 0; var body: some View { EmptyView() } }\n' \
        > "$probe/p.swift"
    SDKROOT="$1" xcrun swiftc -typecheck -sdk "$1" -target arm64-apple-macos15.0 "$probe/p.swift" \
        >/dev/null 2>&1
    ok=$?
    rm -rf "$probe"
    return $ok
}

# Only an SDK whose SwiftUI mentions SwiftUIMacros can need the plugin, so
# the (slower) compile probe runs only then. The answer is cached per SDK and
# compiler, since the Makefile asks several times per build.
pick_sdk() {
    default=$(xcrun --show-sdk-path 2>/dev/null) || return 0
    default=$(cd "$default" 2>/dev/null && pwd -P) || return 0
    interface="$default/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-macos.swiftinterface"
    grep -q SwiftUIMacros "$interface" 2>/dev/null || return 0

    key="$default|$(xcrun swiftc --version 2>/dev/null | head -1)"
    cache="$BUILD_DIR/toolchain-sdk.cache"
    if [ -f "$cache" ] && [ "$(head -1 "$cache")" = "$key" ]; then
        sed -n 2p "$cache"
        return 0
    fi

    chosen=""
    if ! sdk_compiles_state "$default"; then
        # Newest first; versioned directories only (MacOSX.sdk etc. are
        # symlinks). Command Line Tools keep SDKs in SDKs/, Xcode in its platform.
        candidates=$(
            for dir in "$DEV/SDKs" "$DEV/Platforms/MacOSX.platform/Developer/SDKs"; do
                ls "$dir" 2>/dev/null | grep -E '^MacOSX[0-9.]+\.sdk$' | sed "s|^|$dir/|"
            done | awk -F/ '{ print $NF "\t" $0 }' | sort -V -r -k 1,1 | cut -f 2
        )
        for sdk in $candidates; do
            [ -L "$sdk" ] && continue
            [ "$(cd "$sdk" && pwd -P)" = "$default" ] && continue
            if sdk_compiles_state "$sdk"; then
                chosen=$sdk
                echo "note: building against $(basename "$sdk"): $(basename "$default")'s SwiftUI needs Xcode's macro plugin" >&2
                break
            fi
        done
        if [ -z "$chosen" ]; then
            echo "warning: $default can't compile SwiftUI's @State with this toolchain and no other SDK can; install Xcode." >&2
        fi
    fi
    mkdir -p "$BUILD_DIR"
    printf '%s\n%s\n' "$key" "$chosen" > "$cache"
    printf '%s\n' "$chosen"
}

sdk=$(pick_sdk)
if [ -n "$sdk" ]; then
    printf 'export SDKROOT=%s;\n' "'$sdk'"
fi

# ── 2. Metal ──────────────────────────────────────────────────────────────────

# SwiftPM writes the absolute path of the `metal` it found into its saved
# build plans and reuses them. When that toolchain is later unmounted (or
# remounted elsewhere), every build fails with "unable to spawn process
# …/metal". Drop the plans then; SwiftPM re-plans (seconds) on the next build.
plans="$BUILD_DIR/out/Intermediates.noindex/XCBuildData"
if [ -d "$plans" ]; then
    for tool in $(grep -ohs '"/[^"]*/usr/bin/metal"' "$plans"/*.xcbuilddata/manifest.json | tr -d '"' | sort -u); do
        if [ ! -x "$tool" ]; then
            echo "note: dropping SwiftPM's saved build plans (they point at a Metal compiler that's gone: $tool)" >&2
            rm -rf "$plans"
            break
        fi
    done
fi

xcrun -f metal >/dev/null 2>&1 && exit 0

mountpoint="$BUILD_DIR/metal-toolchain"
metal_bin="$mountpoint/Metal.xctoolchain/usr/bin"
if [ ! -x "$metal_bin/metal" ]; then
    image=$(ls /System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain/*.asset/AssetData/Restore/*.dmg 2>/dev/null | head -1)
    if [ -z "$image" ]; then
        echo "warning: no Metal toolchain found; run: xcodebuild -downloadComponent MetalToolchain (needs Xcode)" >&2
        exit 0
    fi
    mkdir -p "$mountpoint"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$image" >/dev/null 2>&1
fi
if [ -x "$metal_bin/metal" ]; then
    printf 'export PATH=%s:"$PATH";\n' "'$(cd "$metal_bin" && pwd -P)'"
fi
