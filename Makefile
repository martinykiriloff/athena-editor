# Athena — build, bundle, and package targets
# Usage:
#   make          → release .app bundle (default)
#   make run      → debug build + launch immediately
#   make dmg      → release .app wrapped in a distributable DMG
#   make dmg-pretty → DMG with drag-to-Applications window (needs create-dmg)
#   make test     → run Swift test suite
#   make clean    → remove all build artefacts

# ── Config ─────────────────────────────────────────────────────────────────────

APP_NAME    := Athena
VERSION     := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" \
                   XcodeConfig/Info.plist 2>/dev/null || echo "1.0")
BUILD_DIR   := .build
# Apple Silicon only. Pinning the triple keeps a build on an Intel Mac or an
# Intel CI runner from silently producing an x86_64 app.
ARCH        := arm64
TRIPLE      := $(ARCH)-apple-macosx
# Ask SwiftPM where it really writes products: newer toolchains emit to
# .build/out/Products/<Config>, leaving .build/<triple>/<config> as a stale
# copy from an older toolchain — copying from there bundles an old binary.
# Recursive (=) so SWIFT_ENV, defined below, is expanded lazily.
RELEASE_DIR  = $(shell $(SWIFT_ENV) swift build -c release --triple $(TRIPLE) --show-bin-path)
DEBUG_DIR    = $(shell $(SWIFT_ENV) swift build --triple $(TRIPLE) --show-bin-path)
RELEASE_BIN  = $(RELEASE_DIR)/$(APP_NAME)
DEBUG_BIN    = $(DEBUG_DIR)/$(APP_NAME)
APP_BUNDLE  := $(APP_NAME).app
DMG_NAME    := $(APP_NAME)-$(VERSION).dmg

# Ad-hoc sign by default (no Apple ID required).
# For a notarised release build override on the command line:
#   make dmg SIGN_ID="Developer ID Application: Your Name (TEAMID)"
SIGN_ID     := -

# SPM uses git internally; unset the env vars the shell hook injects. Then
# repair a bare Command Line Tools toolchain if it needs it (an SDK whose
# SwiftUI needs Xcode's macro plugin, a missing `metal`) — see
# scripts/toolchain-env.sh. With Xcode it does nothing.
SWIFT_ENV   := unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0; eval "`BUILD_DIR=$(BUILD_DIR) scripts/toolchain-env.sh`";

# ── Swift Testing on bare Xcode Command Line Tools ────────────────────────────
# When only Xcode Command Line Tools are installed (no Xcode.app), the
# `Testing` module's swiftinterface and its runtime dylibs (libTesting,
# lib_TestingInterop) live under the CLT tree at paths that aren't part of the
# toolchain's default module/framework search path or rpath. Without them,
# `import Testing` fails to compile, and — this is the part that actually
# matters for `make test` reliably reporting a result — `swift test` silently
# builds without ever invoking the test run. Passing these explicitly forces a
# correct build *and* run. A full Xcode.app installation resolves `Testing`
# through its own toolchain paths, so this is a no-op there.
DEVELOPER_DIR    := $(shell xcode-select -p 2>/dev/null)
CLT_FRAMEWORKS   := $(DEVELOPER_DIR)/Library/Developer/Frameworks
CLT_INTEROP_LIB  := $(DEVELOPER_DIR)/Library/Developer/usr/lib
ifeq ($(shell test -d "$(CLT_FRAMEWORKS)/Testing.framework" 2>/dev/null && echo yes),yes)
TEST_FLAGS := -Xswiftc -F -Xswiftc "$(CLT_FRAMEWORKS)" \
              -Xlinker -F -Xlinker "$(CLT_FRAMEWORKS)" \
              -Xlinker -rpath -Xlinker "$(CLT_FRAMEWORKS)" \
              -Xlinker -rpath -Xlinker "$(CLT_INTEROP_LIB)"
else
TEST_FLAGS :=
endif

# ── Phony targets ──────────────────────────────────────────────────────────────

.PHONY: notarize notarize-check all run build-debug build-release bundle dmg dmg-pretty test bench-fim icon clean open help

all: bundle

# ── Run (debug build, bundle for a stable code identity, launch) ─────────────
# macOS privacy grants (Full Disk Access, per-folder prompts, etc.) are keyed
# to the app's code identity. Launching the loose .build/debug/Athena binary
# directly gives it no bundle identity at all, and its ad-hoc signature hash
# changes on every rebuild — so macOS treats it as a brand-new, unapproved
# binary each time and re-prompts for every protected folder. Bundling it as
# Athena.app (same steps as `bundle`, same signing identity) before launch
# keeps that identity stable across debug rebuilds. Run the binary in place
# (not `open`) so stdout/stderr stay attached to this terminal.

run: build-debug
	@echo "📦 Assembling $(APP_BUNDLE) (debug)…"
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	@cp "$(DEBUG_BIN)"                        "$(APP_BUNDLE)/Contents/MacOS/"
	@cp XcodeConfig/Info.plist                "$(APP_BUNDLE)/Contents/"
	@cp XcodeConfig/AppIcon.icns              "$(APP_BUNDLE)/Contents/Resources/"
	@cp XcodeConfig/Athena.entitlements       "$(APP_BUNDLE)/Contents/Resources/"
	@cp -R "$(DEBUG_DIR)/"*.bundle            "$(APP_BUNDLE)/Contents/Resources/" 2>/dev/null || true
	@printf 'APPL????'                      > "$(APP_BUNDLE)/Contents/PkgInfo"
	@codesign --force --deep --sign "$(SIGN_ID)" \
	    --entitlements XcodeConfig/Athena.entitlements \
	    "$(APP_BUNDLE)"
	@echo "▶  Launching $(APP_NAME) (debug)…"
	@"$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"

# ── App icon ──────────────────────────────────────────────────────────────────

# Regenerates AppIcon.icns from the vector source in XcodeConfig/IconGen.swift.
# Only needed when the icon artwork changes — the .icns is committed.
icon:
	@echo "🎨 Rendering app icon…"
	@rm -rf XcodeConfig/AppIcon.iconset
	@$(SWIFT_ENV) swift XcodeConfig/IconGen.swift bronze XcodeConfig/AppIcon.iconset
	@iconutil -c icns XcodeConfig/AppIcon.iconset -o XcodeConfig/AppIcon.icns
	@echo "✅ XcodeConfig/AppIcon.icns"

# ── Builds ────────────────────────────────────────────────────────────────────

build-debug:
	@echo "🔨 Building debug…"
	$(SWIFT_ENV) swift build --triple $(TRIPLE)

build-release:
	@echo "🔨 Building release…"
	$(SWIFT_ENV) swift build -c release --triple $(TRIPLE)

# ── .app bundle ───────────────────────────────────────────────────────────────

bundle: build-release
	@echo "📦 Assembling $(APP_BUNDLE)…"
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	@cp "$(RELEASE_BIN)"                      "$(APP_BUNDLE)/Contents/MacOS/"
	@cp XcodeConfig/Info.plist                "$(APP_BUNDLE)/Contents/"
	@cp XcodeConfig/AppIcon.icns              "$(APP_BUNDLE)/Contents/Resources/"
	@cp XcodeConfig/Athena.entitlements       "$(APP_BUNDLE)/Contents/Resources/"
	@# SwiftPM resource bundles (Material icon set). Without this the app
	@# launches with no file icons.
	@cp -R "$(RELEASE_DIR)/"*.bundle          "$(APP_BUNDLE)/Contents/Resources/" 2>/dev/null || true
	@printf 'APPL????'                      > "$(APP_BUNDLE)/Contents/PkgInfo"
	@test "$$(lipo -archs "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)")" = "$(ARCH)" || \
	    { echo "❌ $(APP_NAME) binary is not $(ARCH)-only"; exit 1; }
	@echo "✍️  Code-signing ($(SIGN_ID))…"
	@codesign --force --deep --sign "$(SIGN_ID)" \
	    --entitlements XcodeConfig/Athena.entitlements \
	    "$(APP_BUNDLE)"
	@echo "✅ $(APP_BUNDLE) ready"

# ── DMG (plain hdiutil) ───────────────────────────────────────────────────────

dmg: bundle
	@echo "💿 Creating $(DMG_NAME)…"
	@rm -f "$(DMG_NAME)"
	@hdiutil create \
	    -volname "$(APP_NAME)" \
	    -srcfolder "$(APP_BUNDLE)" \
	    -ov -format UDZO \
	    "$(DMG_NAME)"
	@echo "✅ $(DMG_NAME) ready"

# ── DMG (polished drag-to-Applications window) ────────────────────────────────

dmg-pretty: bundle
	@command -v create-dmg >/dev/null 2>&1 || \
	    { echo "❌ create-dmg not found — run: brew install create-dmg"; exit 1; }
	@echo "💿 Creating polished $(DMG_NAME)…"
	@rm -f "$(DMG_NAME)"
	@create-dmg \
	    --volname "$(APP_NAME)" \
	    --window-size 600 380 \
	    --background-color "#1E1E1E" \
	    --icon-size 128 \
	    --icon "$(APP_BUNDLE)" 150 175 \
	    --app-drop-link 450 175 \
	    "$(DMG_NAME)" \
	    "$(APP_BUNDLE)"
	@echo "✅ $(DMG_NAME) ready"

# ── Notarisation (UNTESTED: needs Apple Developer credentials) ─────────────────
# Requires a notarytool keychain profile created once with:
#   xcrun notarytool store-credentials <profile> --apple-id ... --team-id ... --password ...
# then:  make notarize NOTARY_PROFILE=<profile> SIGN_ID="Developer ID Application: Name (TEAMID)"
# This target has never been run; it needs a paid Apple Developer account.

notarize-check:
	@test -n "$(NOTARY_PROFILE)" || { echo "❌ NOTARY_PROFILE is not set (name of an 'xcrun notarytool store-credentials' profile). Aborting."; exit 1; }
	@test "$(SIGN_ID)" != "-" || { echo "❌ SIGN_ID must be a 'Developer ID Application' identity, not ad-hoc. Aborting."; exit 1; }

notarize: notarize-check
	@$(MAKE) dmg SIGN_ID="$(SIGN_ID)"
	xcrun notarytool submit "$(DMG_NAME)" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "$(DMG_NAME)"
	@shasum -a 256 "$(DMG_NAME)" > "$(DMG_NAME).sha256"
	@echo "✅ Notarised $(DMG_NAME); checksum in $(DMG_NAME).sha256"

# ── Tests ─────────────────────────────────────────────────────────────────────

# Tests keep Athena's data in a throwaway folder (a fresh mktemp -d per run,
# left for macOS to clear), never the user's ~/Library/Application Support/
# Athena — settings, Claude sessions, history, bookmarks (AthenaPaths honours
# ATHENA_APPLICATION_SUPPORT). One shell line, so both runs share the folder.
test:
	@echo "🧪 Running tests…"
	@set -e; set -o pipefail; export ATHENA_APPLICATION_SUPPORT="$$(mktemp -d -t athena-test-support)"; \
	log="$$(mktemp -t athena-test-log)"; \
	$(SWIFT_ENV) swift test $(TEST_FLAGS) --skip AthenaFileWatchTests 2>&1 | tee "$$log"; \
	grep -q "Test run with .* passed" "$$log" || { echo "❌ The test run ended without its summary: it stopped partway, so not every test ran."; exit 1; }; \
	echo "🧪 Running FileWatchService tests (own process — see AthenaFileWatchTests' header comment)…"; \
	$(SWIFT_ENV) swift test $(TEST_FLAGS) --filter AthenaFileWatchTests 2>&1 | tee "$$log"; \
	grep -q "Test run with .* passed" "$$log" || { echo "❌ The FileWatchService run ended without its summary."; exit 1; }

# Local-model ghost-text benchmark (needs Ollama running and the models
# pulled). Override ATHENA_FIM_MODELS / ATHENA_OLLAMA to choose what to measure.
bench-fim:
	@echo "📏 Fill-in-middle benchmark (look for [fim] lines)…"
	ATHENA_FIM_BENCH=1 $(SWIFT_ENV) swift test $(TEST_FLAGS) --filter InlineCompletionBenchmark

# ── Open in Xcode (for GUI archive / notarisation) ────────────────────────────

open:
	open Package.swift

# ── Clean ─────────────────────────────────────────────────────────────────────

clean:
	@echo "🧹 Cleaning…"
	@# A Metal toolchain mounted by scripts/toolchain-env.sh lives in .build.
	@hdiutil detach "$(BUILD_DIR)/metal-toolchain" >/dev/null 2>&1 || true
	@rm -rf "$(BUILD_DIR)" "$(APP_BUNDLE)" "$(APP_NAME)"-*.dmg
	@echo "✅ Clean"

# ── Help ──────────────────────────────────────────────────────────────────────

help:
	@echo ""
	@echo "  make              build release .app bundle"
	@echo "  make run          debug build + launch app"
	@echo "  make dmg          release DMG  →  $(APP_NAME)-<version>.dmg"
	@echo "  make dmg-pretty   polished DMG (needs: brew install create-dmg)"
	@echo "  make test         run Swift test suite"
	@echo "  make bench-fim    benchmark local ghost-text models (needs Ollama)"
	@echo "  make icon         re-render the app icon from IconGen.swift"
	@echo "  make open         open Package.swift in Xcode"
	@echo "  make clean        remove .build/, .app, .dmg files"
	@echo ""
	@echo "  Signed build:  make dmg SIGN_ID='Developer ID Application: Name (TEAMID)'"
	@echo ""
