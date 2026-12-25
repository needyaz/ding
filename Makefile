# Ding — build / run / test entry points. Run `make` for the list, `make menu` to pick.
#
# Annotate every public target with `## [Category] description` on the line
# directly above it; `help` and `menu` both read those lines.

APP_NAME  := Ding
BUNDLE_ID ?= blue.luci.Ding
# Test builds use a separate dev app so running the checks never launches, quits or resets the installed Ding.
DEV_APP_NAME  := Ding Dev
DEV_BUNDLE_ID := $(BUNDLE_ID).dev
# Your Apple developer team ID, for building a copy under your own identity (see README). Empty keeps the project's.
TEAM ?=
PROJECT   := $(APP_NAME).xcodeproj
BUILD_DIR := build
APP_PATH  := $(BUILD_DIR)/Build/Products/Debug/$(APP_NAME).app

# Without an Apple development certificate in the keychain, debug builds sign ad hoc: no team, no provisioning, no entitlements.
# With one, this stays empty and the commands are exactly as before.
ADHOC_SIGNING := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q 'Apple Development' || echo 'CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_ENTITLEMENTS=')

XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -configuration Debug -derivedDataPath $(BUILD_DIR) -allowProvisioningUpdates \
  DING_BUNDLE_ID=$(BUNDLE_ID) $(if $(TEAM),DEVELOPMENT_TEAM=$(TEAM)) $(ADHOC_SIGNING)

# The same build under the dev identity: separate bundle id (and tests id), product name and app group, all derived from BUNDLE_ID.
XCODEBUILD_DEV := xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -configuration Debug -derivedDataPath $(BUILD_DIR) -allowProvisioningUpdates \
  DING_BUNDLE_ID=$(DEV_BUNDLE_ID) DING_TESTS_BUNDLE_ID=$(DEV_BUNDLE_ID).tests 'DING_PRODUCT_NAME=$(DEV_APP_NAME)' $(if $(TEAM),DEVELOPMENT_TEAM=$(TEAM)) $(ADHOC_SIGNING)

# Code coverage for the app tests: off by default (coverage merging can hang xcodebuild); `make coverage` turns it on.
# Plain assignment, so a COVERAGE variable in the environment cannot change it; only the command line can.
COVERAGE := NO

# Tool paths come from the environment when it names them (XCODEGEN=/opt/x/xcodegen make build). A failed check prints one
# line starting FAIL:, keeps its full output in the log folder (PICARD_LOG_DIR, else build/logs), and every command that can
# wait runs under a deadline (DEADLINE seconds, the whole command killed when it passes).
XCODEGEN ?= xcodegen
DENO     ?= deno
SWIFT    ?= swift
PERL     ?= perl
DEADLINE ?= 3000
LOG_DIR  := $(if $(PICARD_LOG_DIR),$(PICARD_LOG_DIR),$(BUILD_DIR)/logs)
WITHIN   := $(PERL) -e 'alarm shift; exec @ARGV or die "exec failed\n"' $(DEADLINE)
NEED_DENO = @command -v $(DENO) >/dev/null 2>&1 || { echo "FAIL: deno not found (install it, or set DENO to its path)"; exit 1; }

# The unit tests are not hosted in the app (the check user has no desktop session, so testmanagerd cannot be reached):
# the bundle is built with build-for-testing and run directly by xctest.
TEST_PRODUCTS := $(BUILD_DIR)/Build/Products/Debug
UNIT_BUNDLE   := $(TEST_PRODUCTS)/DingTests.xctest

.DEFAULT_GOAL := help

# Per-machine identity, gitignored (see make/local.*.mk.example and DISTRIBUTION.md). Defaults to a dev box.
-include make/local.mk
BOX_NAME ?= dev

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------

.PHONY: run
## [Run] Build, then (re)launch Ding — look for the bell in the menu bar
run: build stop
	open $(APP_PATH)
	@echo "Ding is a menu bar app: no Dock icon. Look for the bell at the top right."

.PHONY: stop
## [Run] Quit the installed Ding (run by hand; the tests never use it)
stop:
	-@pkill -x $(APP_NAME) && echo "Stopped $(APP_NAME)" || true

.PHONY: stop-dev
## [Run] Quit a running Ding Dev, the app the tests launch
stop-dev:
	-@pkill -x "$(DEV_APP_NAME)" && echo "Stopped $(DEV_APP_NAME)" || true

# The MCP handshake and tool list, against the helper of the app $(1): it prints the server and its tools.
mcp_smoke = printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | $(WITHIN) $(1)/Contents/Helpers/ding-mcp \
  | python3 -c 'import sys, json; r = [json.loads(l) for l in sys.stdin]; i = r[0]["result"]; print("server:", i["serverInfo"]["name"], i["serverInfo"]["version"], "· protocol", i["protocolVersion"]); print("tools: ", ", ".join(t["name"] for t in r[1]["result"]["tools"]))' \
  || { echo "FAIL: the MCP helper of $(1) did not answer the handshake and tool list"; exit 1; }

.PHONY: mcp-smoke
## [Run] Smoke-test the bundled MCP helper: handshake and tool list (Ding need not be running)
mcp-smoke: build
	@$(call mcp_smoke,$(APP_PATH))

.PHONY: logs
## [Run] Stream Ding's logs (Ctrl-C to stop)
logs:
	log stream --style compact --predicate 'process == "$(APP_NAME)"'

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

.PHONY: build
## [Build] Build the debug app into ./build
build: generate
	@mkdir -p $(LOG_DIR)
	@$(WITHIN) $(XCODEBUILD) -quiet build >$(LOG_DIR)/build.log 2>&1 || { tail -n 40 $(LOG_DIR)/build.log; echo "FAIL: xcodebuild build failed, see $(LOG_DIR)/build.log"; exit 1; }

# An unsigned Release archive for a machine that signs it afterwards. It needs no key and no keychain. Derived data stays in
# build/unsigned: PICARD_OUT_DIR holds the archive only. With no signing, the team identifier prefix is empty, so it is set
# here (the team ID is in project.yml, not a secret) and the app group in Info.plist keeps its team prefix.
UNSIGNED_TEAM_PREFIX ?= $(shell sed -n 's/^ *DEVELOPMENT_TEAM: *\([A-Z0-9]*\).*/\1./p' project.yml | head -n 1)
UNSIGNED_VERSION     ?= 1.0.$(PICARD_BUILD_NUMBER)

.PHONY: unsigned-macos
## [Build] Unsigned Release archive at PICARD_OUT_DIR/app.xcarchive, build number PICARD_BUILD_NUMBER (no key, no keychain)
unsigned-macos: generate
	@test -n "$(PICARD_OUT_DIR)" || { echo "FAIL: PICARD_OUT_DIR is empty: nothing was built"; exit 1; }
	@test -n "$(PICARD_BUILD_NUMBER)" || { echo "FAIL: PICARD_BUILD_NUMBER is empty: nothing was built"; exit 1; }
	@mkdir -p $(LOG_DIR) "$(PICARD_OUT_DIR)"
	@rm -rf "$(PICARD_OUT_DIR)/app.xcarchive"
	@$(WITHIN) xcodebuild archive -project $(PROJECT) -scheme $(APP_NAME) -configuration Release -destination 'generic/platform=macOS' \
	  -derivedDataPath $(BUILD_DIR)/unsigned -archivePath "$(PICARD_OUT_DIR)/app.xcarchive" \
	  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
	  CURRENT_PROJECT_VERSION=$(PICARD_BUILD_NUMBER) MARKETING_VERSION=$(UNSIGNED_VERSION) 'TeamIdentifierPrefix=$(UNSIGNED_TEAM_PREFIX)' \
	  >$(LOG_DIR)/unsigned-macos.log 2>&1 || { tail -n 40 $(LOG_DIR)/unsigned-macos.log; echo "FAIL: the unsigned archive failed, see $(LOG_DIR)/unsigned-macos.log"; exit 1; }
	@test -d "$(PICARD_OUT_DIR)/app.xcarchive" || { echo "FAIL: xcodebuild left no archive"; exit 1; }

# Where Ding writes the images: a sandboxed (signed) build into its container, an ad hoc signed one into the user's
# temporary folder. Every scene must come out (ScreenshotScenes.swift has seven).
SHOTS_COUNT := 7
SHOTS_BOX   := $(HOME)/Library/Containers/$(BUNDLE_ID)/Data/tmp/shots
SHOTS_TMP   := $(shell getconf DARWIN_USER_TEMP_DIR 2>/dev/null)shots

.PHONY: screenshots
## [Build] Render the App Store screenshots from the real views with fixture data (quits a running Ding)
screenshots: build stop
	@mkdir -p listing/screenshots/en-US
	@rm -f "$(SHOTS_BOX)/"*.png "$(SHOTS_TMP)/"*.png
	@# With a desktop session: launch in screenshot mode, then `open` the running app again; for the regular app it
	@# becomes during this run, that brings it forward. Controls only draw in their live colors in an active app.
	@# Without one (a build machine, an SSH login) `open` cannot launch anything: the binary is run directly, and
	@# draws its controls as an active app would (see ScreenshotMode.swift).
	@if launchctl print gui/$$(id -u) >/dev/null 2>&1; then \
	  sleep 2; open -W $(APP_PATH) --args --screenshots & sleep 3; open $(APP_PATH); wait; \
	else \
	  LLVM_PROFILE_FILE=/dev/null $(WITHIN) $(APP_PATH)/Contents/MacOS/$(APP_NAME) --screenshots; \
	fi
	@dir="$(SHOTS_BOX)"; ls "$$dir"/*.png >/dev/null 2>&1 || dir="$(SHOTS_TMP)"; \
	  n=$$(ls "$$dir"/*.png 2>/dev/null | wc -l | tr -d ' '); \
	  test "$$n" = "$(SHOTS_COUNT)" || { echo "FAIL: Ding rendered $$n screenshots, not $(SHOTS_COUNT)"; exit 1; }; \
	  rm -f listing/screenshots/en-US/*.png; \
	  cp "$$dir"/*.png listing/screenshots/en-US/
	@ls -1 listing/screenshots/en-US

SHOTS_SRC      := listing/screenshots/en-US
SITE_SHOTS_OUT ?= $(BUILD_DIR)/site/shots

.PHONY: site-shots
## [Build] Make the website's 1280px-wide WebP copies of the committed screenshots into build/site/shots (nothing else goes there)
site-shots:
	@sh scripts/site_shots.sh $(SHOTS_SRC) $(SITE_SHOTS_OUT)

# The Xcode project is generated from project.yml and gitignored. build/test depend on this
# (it's fast) so newly added source files are always picked up.
.PHONY: generate
## [Build] Regenerate Ding.xcodeproj from project.yml
generate:
	@command -v $(XCODEGEN) >/dev/null 2>&1 || { echo "FAIL: xcodegen not found (install it, or set XCODEGEN to its path)"; exit 1; }
	@$(WITHIN) $(XCODEGEN) generate --quiet || { echo "FAIL: xcodegen could not generate $(PROJECT) from project.yml"; exit 1; }

.PHONY: xcode
## [Build] Open the project in Xcode
xcode: generate
	open $(PROJECT)

.PHONY: clean
## [Build] Remove build output and the generated Xcode project
clean: stop
	rm -rf $(BUILD_DIR) $(PROJECT) .build

# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

# PICARD_TESTS (newline-separated references such as Tests/DingCoreTests/FooTests.swift::FooTests/testBar, or a bare file)
# narrows test-core and test-app to those tests, through scripts/picard_tests.sh. A reference that matches nothing fails with
# a FAIL: line. Unset or blank, everything runs. With a selection, test-listing and test-bundle (not tests of a named file) are skipped.
FULL_ONLY := $(if $(strip $(PICARD_TESTS)),,1)
empty :=
space := $(empty) $(empty)
# For each runner: the helper's exit status (3: no entry is for this runner, so it is skipped) and the filter it prints.
PICARD_SWIFT_RC := $(if $(FULL_ONLY),0,$(shell sh scripts/picard_tests.sh swift >/dev/null 2>&1; echo $$?))
PICARD_APP_RC   := $(if $(FULL_ONLY),0,$(shell sh scripts/picard_tests.sh xctest >/dev/null 2>&1; echo $$?))
SWIFT_ONLY := $(if $(filter 0,$(PICARD_SWIFT_RC)),$(shell sh scripts/picard_tests.sh swift 2>/dev/null))
XCTEST_ONLY := $(if $(filter 0,$(PICARD_APP_RC)),$(if $(FULL_ONLY),,-XCTest '$(shell sh scripts/picard_tests.sh xctest 2>/dev/null)'$(space)))

# Every test target writes $(LOG_DIR)/picard-results.tsv: one line for each test that was to run, <status> <file> <name>
# (tab separated), also when tests fail. Each step appends its own lines; with PICARD_TESTS, a listed test that no step
# ran is written as "did not run". The readers are scripts/picard (picard-base, kept unchanged) and scripts/picard_results.py.
RESULTS_ENV  := PICARD_LOG_DIR='$(abspath $(LOG_DIR))'
RESULTS      := $(RESULTS_ENV) python3 -B scripts/picard/results.py
DENO_RESULTS := $(RESULTS_ENV) python3 -B scripts/picard_results.py deno
RESULTS_FILL := $(RESULTS_ENV) python3 -B scripts/picard_results.py fill

# The steps of `test` and `test-apple` run one after another, each in its own make: a failed step does not stop the
# later ones, so every test that was to run gets its line; the target fails if any step did.
.PHONY: test
## [Tests] Host unit tests: core unit tests and the store-listing tool tests (nothing that needs the Mac app; see test-apple). PICARD_TESTS narrows to the named tests
test:
	@rm -f $(LOG_DIR)/picard-results.tsv
	@rc=0; \
	  $(MAKE) --no-print-directory test-core || rc=1; \
	  $(MAKE) --no-print-directory test-listing || rc=1; \
	  exit $$rc

.PHONY: test-apple
## [Tests] Everything that needs the Mac app: the app tests (unhosted, run by xctest), the Release bundle check and the MCP smoke test of that bundle
test-apple:
	@rm -f $(LOG_DIR)/picard-results.tsv
	@rc=0; \
	  echo "picard part: test-app"; $(MAKE) --no-print-directory test-app || rc=1; \
	  echo "picard part: test-bundle"; $(MAKE) --no-print-directory test-bundle || rc=1; \
	  echo "picard part: mcp-smoke"; $(MAKE) --no-print-directory bundle-mcp-smoke || rc=1; \
	  exit $$rc

BUNDLE_APP := $(BUILD_DIR)/bundle-check/Build/Products/Release/$(APP_NAME).app

.PHONY: test-bundle
## [Tests] Release build of Ding.app (unsigned): every @rpath library of the app and its helpers resolves inside the bundle
test-bundle: generate
	$(NEED_DENO)
	@mkdir -p $(LOG_DIR)
	@$(if $(FULL_ONLY),:,echo "test-bundle: skipped, PICARD_TESTS names the tests to run")
	@$(if $(FULL_ONLY),$(WITHIN) xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -configuration Release -derivedDataPath $(BUILD_DIR)/bundle-check CODE_SIGNING_ALLOWED=NO build >$(LOG_DIR)/bundle-build.log 2>&1 || { tail -n 40 $(LOG_DIR)/bundle-build.log; echo "FAIL: the Release build failed (see $(LOG_DIR)/bundle-build.log)"; exit 1; },:)
	@$(if $(FULL_ONLY),$(WITHIN) $(DENO) run --allow-read --allow-run=otool scripts/bundle_check.ts $(BUNDLE_APP) || { echo "FAIL: the app bundle check found a library that does not resolve inside the bundle"; exit 1; },:)

.PHONY: bundle-mcp-smoke
## [Tests] The MCP smoke test (as mcp-smoke) against the helper of the Release app test-bundle built: no build of its own
bundle-mcp-smoke:
	@$(if $(FULL_ONLY),$(call mcp_smoke,$(BUNDLE_APP)),echo "mcp-smoke: skipped, PICARD_TESTS names the tests to run")

# The three offline checks of listing/. All three run; each that fails prints its FAIL: line and sets rc.
LISTING_CHECK = rc=0; \
  $(WITHIN) $(DENO) run --allow-read --allow-env scripts/listing_metadata.ts check || { echo "FAIL: listing/metadata.json breaks Apple's limits"; rc=1; }; \
  $(WITHIN) $(DENO) run --allow-read scripts/listing_screenshots.ts check || { echo "FAIL: listing/ screenshots break Apple's limits"; rc=1; }; \
  $(WITHIN) $(DENO) run --allow-read scripts/store_setup.ts check || { echo "FAIL: listing/app.json breaks Apple's limits"; rc=1; }

.PHONY: test-listing
## [Tests] Store-listing tools (Deno): diff/plan logic, Apple's limits, and a check of listing/ (offline, no credentials)
test-listing:
	@command -v $(DENO) >/dev/null 2>&1 || { $(RESULTS_FILL); echo "FAIL: deno not found (install it, or set DENO to its path)"; exit 1; }
	@mkdir -p $(LOG_DIR)
	@rm -f $(LOG_DIR)/test-listing.xml
	@$(LISTING_CHECK); \
	  $(if $(FULL_ONLY),$(WITHIN) $(DENO) test --allow-read --allow-run=make scripts/ --junit-path=$(LOG_DIR)/test-listing.xml || { echo "FAIL: the store-listing tool tests failed"; rc=1; }; $(DENO_RESULTS) $(LOG_DIR)/test-listing.xml || rc=1,echo "test-listing: skipped, PICARD_TESTS names the tests to run"; $(RESULTS_FILL) || rc=1); \
	  exit $$rc

.PHONY: listing-check
## [Build] Validate listing/ (metadata.json, app.json, screenshots) against Apple's limits (offline)
listing-check:
	$(NEED_DENO)
	@$(LISTING_CHECK); exit $$rc

.PHONY: test-core
## [Tests] DingCore unit tests (link detection, opener routing, grouping, scheduling)
test-core:
	@mkdir -p $(LOG_DIR)
	@rm -f $(LOG_DIR)/test-core.log
	@sh scripts/picard_tests.sh swift >/dev/null || { rc=$$?; test $$rc = 3 || $(RESULTS_FILL); test $$rc = 3; }
	@$(if $(filter 3,$(PICARD_SWIFT_RC)),echo "test-core: PICARD_TESTS names no DingCore test: nothing to run"; $(RESULTS_FILL),rc=0; r=0; $(WITHIN) $(SWIFT) test $(SWIFT_ONLY) >$(LOG_DIR)/test-core.log 2>&1 || rc=$$?; $(RESULTS) xcode $(LOG_DIR)/test-core.log --sources Tests || r=1; test $$rc = 0 || { tail -n 40 $(LOG_DIR)/test-core.log; echo "FAIL: swift test failed, see $(LOG_DIR)/test-core.log"; exit 1; }; test $$r = 0)

.PHONY: test-app
## [Tests] App-layer tests: build-for-testing, then the unhosted bundle run by xctest (quits only this checkout's Ding Dev first, never the installed Ding)
test-app: generate
	@# Anchored at the start of the command line, so the shell running this recipe is not matched.
	@# The build folder by its real path (symbolic links resolved, also when it does not exist yet), regex characters escaped.
	@b='$(subst ','\'',$(abspath $(BUILD_DIR)))'; if [ -d "$$b" ]; then real=$$(cd "$$b" && pwd -P); else real=$$(cd "$$(dirname "$$b")" 2>/dev/null && pwd -P)/$$(basename "$$b"); fi; \
	  pat=$$(printf '%s' "$$real" | sed 's/[].*^$$+?(){}|\\/[]/\\&/g'); \
	  pkill -f "^$$pat/.*/$(DEV_APP_NAME)" || true
	@# Not `xcodebuild test`: with no desktop session testmanagerd cannot be reached. The bundle is built, then run directly.
	@# PICARD_TESTS narrows the run to the named classes or tests (xctest -XCTest, with the DingTests class and test names).
	@# scripts/picard_tests.sh prints the FAIL: line itself when an entry matches nothing; exit 3 means no entry is for this bundle.
	@# Whenever the run stops before xctest has a log, the listed tests still get their "did not run" lines.
	@mkdir -p $(LOG_DIR)
	@sh scripts/picard_tests.sh xctest >/dev/null || { rc=$$?; test $$rc = 3 || $(RESULTS_FILL); test $$rc = 3; }
	@$(if $(filter 3,$(PICARD_APP_RC)),echo "test-app: PICARD_TESTS names no app test: nothing to run"; $(RESULTS_FILL),rm -f $(LOG_DIR)/ding-*.profraw $(LOG_DIR)/xctest.log)
	@$(if $(filter 3,$(PICARD_APP_RC)),:,$(MAKE) --no-print-directory build-for-testing COVERAGE=$(COVERAGE) || { rc=$$?; $(RESULTS_FILL); exit $$rc; })
	@$(if $(filter 3,$(PICARD_APP_RC)),:,test -d $(UNIT_BUNDLE) || { $(RESULTS_FILL); echo "FAIL: build-for-testing built no $(UNIT_BUNDLE)"; exit 1; })
	@$(if $(filter 3,$(PICARD_APP_RC)),:,rc=0; r=0; LLVM_PROFILE_FILE='$(abspath $(LOG_DIR))/ding-%p.profraw' DYLD_FRAMEWORK_PATH='$(abspath $(TEST_PRODUCTS))' $(WITHIN) xcrun xctest $(XCTEST_ONLY)$(UNIT_BUNDLE) >$(LOG_DIR)/xctest.log 2>&1 || rc=$$?; \
		$(RESULTS) xcode $(LOG_DIR)/xctest.log --sources DingTests || r=1; \
		test $$rc = 0 || { echo "Failing tests:"; grep -E ': error: ' $(LOG_DIR)/xctest.log | head -n 60; tail -n 5 $(LOG_DIR)/xctest.log; \
		echo "FAIL: the app tests failed or did not finish, see $(LOG_DIR)/xctest.log"; exit 1; }; test $$r = 0)
	@$(if $(filter 3,$(PICARD_APP_RC)),:,grep -Eq 'Executed [1-9][0-9]* tests?, with 0 failures' $(LOG_DIR)/xctest.log || { tail -n 5 $(LOG_DIR)/xctest.log; echo "FAIL: xctest ran no test, see $(LOG_DIR)/xctest.log"; exit 1; })

.PHONY: build-for-testing
## [Build] Compile Ding Dev and the unit-test bundle without running anything (unsigned, no provisioning)
build-for-testing: generate
	@mkdir -p $(LOG_DIR)
	@$(WITHIN) $(subst -allowProvisioningUpdates,,$(XCODEBUILD_DEV)) -quiet build-for-testing -destination 'platform=macOS' -enableCodeCoverage $(COVERAGE) CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO >$(LOG_DIR)/build-for-testing.log 2>&1 || { tail -n 40 $(LOG_DIR)/build-for-testing.log; echo "FAIL: xcodebuild build-for-testing failed, see $(LOG_DIR)/build-for-testing.log"; exit 1; }

.PHONY: coverage
## [Tests] Run all tests and print line coverage for core and app
coverage: stop-dev
	@mkdir -p $(LOG_DIR)
	@$(WITHIN) $(SWIFT) test --enable-code-coverage >$(LOG_DIR)/coverage-core.log 2>&1 || { tail -n 40 $(LOG_DIR)/coverage-core.log; echo "FAIL: the core tests failed, see $(LOG_DIR)/coverage-core.log"; exit 1; }
	@echo "── DingCore (swift test) ──"
	@xcrun llvm-cov report .build/arm64-apple-macosx/debug/DingCorePackageTests.xctest/Contents/MacOS/DingCorePackageTests \
	  -instr-profile=.build/arm64-apple-macosx/debug/codecov/default.profdata -ignore-filename-regex='Tests|\.build' \
	  | awk '$$1 ~ /\.swift$$|^TOTAL$$/ {printf "  %-28s %8s\n", $$1, $$10}'
	@$(MAKE) --no-print-directory test-app COVERAGE=YES >$(LOG_DIR)/coverage-app.log 2>&1 || { tail -n 40 $(LOG_DIR)/coverage-app.log; echo "FAIL: the app tests failed, see $(LOG_DIR)/coverage-app.log"; exit 1; }
	@xcrun llvm-profdata merge -sparse $(LOG_DIR)/ding-*.profraw -o $(BUILD_DIR)/ding.profdata || { echo "FAIL: the app tests wrote no coverage data"; exit 1; }
	@echo "── Ding app (xctest) ──"
	@xcrun llvm-cov report $(UNIT_BUNDLE)/Contents/MacOS/DingTests -instr-profile=$(BUILD_DIR)/ding.profdata \
	  -ignore-filename-regex='DingTests/|Tests/|\.build|SourcePackages|DerivedSources|Vendor' \
	  | awk '$$1 ~ /\.swift$$|^TOTAL$$/ {printf "  %-28s %8s\n", $$1, $$10}'

# ---------------------------------------------------------------------------
# Release (build box only)
# ---------------------------------------------------------------------------

# The TestFlight targets touch the live App Store Connect API key, so they only exist as make rules on the box that
# declares BOX_NAME := prod-build. On any other machine `make testflight` fails with "No rule to make target".
ifeq ($(BOX_NAME),prod-build)
-include make/store.mk
endif

# Delivery for the factory: build exactly the checked-out commit and upload it to TestFlight's internal testers. It never
# pulls, pushes or resets and touches no listing, review submission or public beta. A clean clone has no make/local.mk, so
# the release steps of make/store.mk are made available here for the steps it runs.
.PHONY: deliver-macos
## [Release] Build the checked-out commit and upload it to TestFlight (signing machine only: RELEASE_KIT set, RELEASE_BUILD = commit count)
deliver-macos:
	@test -n "$(RELEASE_KIT)" || { echo "✗ deliver-macos runs on the signing machine only (RELEASE_KIT is empty)"; exit 1; }
	@n=$$(git rev-list --count HEAD); test "$(RELEASE_BUILD)" = "$$n" || \
	  { echo "✗ RELEASE_BUILD is $(RELEASE_BUILD) but the commit count is $$n: nothing was built"; exit 1; }
	@$(MAKE) --no-print-directory BOX_NAME=prod-build _deliver-macos

# The two goals below are for the factory, on the signing machine and in a clean clone of one commit. Neither pulls,
# pushes or resets, and both work with settings given on the command line only (no make/local.mk).
RELEASE_VERSION  ?=
RELEASE_ARTIFACT ?= build/direct/Ding-$(RELEASE_VERSION).zip
STORE_ACTION     ?=
STORE_DRY        ?=
DIRECT_DIR       := build/direct
DIRECT_APP       := $(DIRECT_DIR)/export/$(APP_NAME).app
# The download build is not sandboxed: it defines DING_DIRECT and signs the app and the recorder helper with their own
# entitlements files, chosen per target by name; the other helpers keep theirs. scripts/direct_release.sh sets the same.
DIRECT_SETTINGS  := 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) DING_DIRECT' \
  'CODE_SIGN_ENTITLEMENTS=$$(DING_ENT_$$(TARGET_NAME:c99extidentifier))' \
  DING_ENT_Ding=Ding/DingDirect.entitlements DING_ENT_ding_recorder=DingRecorderHelper/DingRecorderDirect.entitlements \
  DING_ENT_ding_mcp=DingMCPHelper/DingMCP.entitlements DING_ENT_yogurt_audio=DingAudioHelper/DingAudio.entitlements
DIRECT_AUTH      := -authenticationKeyPath $(ASC_KEY_FILEPATH) -authenticationKeyID $(ASC_KEY_ID) -authenticationKeyIssuerID $(ASC_ISSUER_ID)

# Build the Developer ID-signed, notarized, stapled Ding of the checked-out commit and zip it to RELEASE_ARTIFACT.
# It publishes nothing.
.PHONY: download-macos
## [Release] Build the checked-out commit as a notarized download zip at RELEASE_ARTIFACT (signing machine only; publishes nothing)
download-macos:
	@test -n "$(RELEASE_KIT)" || { echo "✗ download-macos runs on the signing machine only (RELEASE_KIT is empty)"; exit 1; }
	@n=$$(git rev-list --count HEAD); test "$(RELEASE_BUILD)" = "$$n" || \
	  { echo "✗ RELEASE_BUILD is $(RELEASE_BUILD) but the commit count is $$n: nothing was built"; exit 1; }
	@test -n "$(RELEASE_VERSION)" || { echo "✗ RELEASE_VERSION is empty: nothing was built"; exit 1; }
	@case "$(RELEASE_ARTIFACT)" in ""|/*|*..*) echo "✗ RELEASE_ARTIFACT must be a path inside the repository"; exit 1;; esac
	@test -n "$(ASC_KEY_ID)" && test -n "$(ASC_ISSUER_ID)" && test -f "$(ASC_KEY_FILEPATH)" || \
	  { echo "✗ ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_FILEPATH must be set: see DISTRIBUTION.md"; exit 1; }
	@$(MAKE) --no-print-directory generate
	rm -rf $(DIRECT_DIR) $(RELEASE_ARTIFACT)
	mkdir -p $(DIRECT_DIR) $(dir $(RELEASE_ARTIFACT))
	xcodebuild archive -quiet -project $(PROJECT) -scheme $(APP_NAME) -configuration Release \
	  -destination 'generic/platform=macOS' -archivePath $(DIRECT_DIR)/$(APP_NAME).xcarchive \
	  CURRENT_PROJECT_VERSION=$(RELEASE_BUILD) MARKETING_VERSION=$(RELEASE_VERSION) DING_BUNDLE_ID=$(BUNDLE_ID) \
	  $(DIRECT_SETTINGS) -allowProvisioningUpdates $(DIRECT_AUTH)
	xcodebuild -exportArchive -quiet -archivePath $(DIRECT_DIR)/$(APP_NAME).xcarchive -exportPath $(DIRECT_DIR)/export \
	  -exportOptionsPlist make/ExportOptions-developer-id.plist -allowProvisioningUpdates $(DIRECT_AUTH)
	codesign --verify --deep --strict $(DIRECT_APP)
	ditto -c -k --keepParent $(DIRECT_APP) $(DIRECT_DIR)/notarize.zip
	xcrun notarytool submit $(DIRECT_DIR)/notarize.zip --wait --key $(ASC_KEY_FILEPATH) --key-id $(ASC_KEY_ID) --issuer $(ASC_ISSUER_ID)
	rm -f $(DIRECT_DIR)/notarize.zip
	xcrun stapler staple $(DIRECT_APP)
	xcrun stapler validate $(DIRECT_APP)
	spctl --assess --type execute --verbose=2 $(DIRECT_APP)
	ditto -c -k --keepParent $(DIRECT_APP) $(RELEASE_ARTIFACT)
	@echo "✓ Ding $(RELEASE_VERSION) (build $(RELEASE_BUILD)) notarized: $(RELEASE_ARTIFACT)"

# One App Store step, named by STORE_ACTION (see scripts/store_release.ts), for RELEASE_VERSION. It builds and sends no binary.
.PHONY: store-macos
## [Release] Do one App Store step, STORE_ACTION=show|version|whats_new|listing|screenshots|previews|subscriptions|settings|submit|go_live (signing machine only)
store-macos:
	@test -n "$(RELEASE_KIT)" || { echo "✗ store-macos runs on the signing machine only (RELEASE_KIT is empty)"; exit 1; }
	@n=$$(git rev-list --count HEAD); test "$(RELEASE_BUILD)" = "$$n" || \
	  { echo "✗ RELEASE_BUILD is $(RELEASE_BUILD) but the commit count is $$n: nothing was done"; exit 1; }
	STORE_ACTION=$(STORE_ACTION) STORE_DRY=$(STORE_DRY) RELEASE_VERSION=$(RELEASE_VERSION) RELEASE_BUILD=$(RELEASE_BUILD) \
	  deno run --allow-net --allow-env --allow-read --allow-run=deno scripts/store_release.ts

# ---------------------------------------------------------------------------
# Utilities
# ---------------------------------------------------------------------------

.PHONY: reset-calendar-permission
## [Utilities] Forget the installed Ding's calendar grant so the permission prompt shows again (run by hand)
reset-calendar-permission: stop
	tccutil reset Calendar $(BUNDLE_ID)

.PHONY: help
## [Utilities] List targets, grouped by category
help:
	@awk -f scripts/makefile_help.awk $(MAKEFILE_LIST)

.PHONY: menu
## [Utilities] Interactive grouped target picker (fzf + preview)
menu:
	@command -v fzf >/dev/null 2>&1 || { echo "fzf not installed — run: brew install fzf"; exit 1; }
	@bash scripts/menu.sh
