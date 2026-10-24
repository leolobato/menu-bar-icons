APP_NAME := MenuBarIcons
PROJECT := $(APP_NAME).xcodeproj
BUILD_DIR := build
RELEASE_APP := $(BUILD_DIR)/Build/Products/Release/$(APP_NAME).app
INSTALL_DIR := /Applications

.PHONY: all project build test test-native install quit clean
all: build

project:
	xcodegen generate

build: project
	xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -configuration Release \
		-destination 'platform=macOS' -derivedDataPath $(BUILD_DIR) build
	codesign --verify --strict --verbose=2 "$(RELEASE_APP)"
	./scripts/verify_signing.sh "$(RELEASE_APP)"

test:
	swift test
	./scripts/check_settings.sh

test-native:
	./scripts/test-native-engine.sh

install: build
	@$(MAKE) --no-print-directory quit
	ditto "$(RELEASE_APP)" "$(INSTALL_DIR)/$(APP_NAME).app"
	open "$(INSTALL_DIR)/$(APP_NAME).app"

quit:
	@pkill -TERM -x $(APP_NAME) || true
	@for i in $$(seq 50); do pgrep -x $(APP_NAME) >/dev/null || exit 0; sleep 0.2; done; \
		echo "$(APP_NAME) did not quit" >&2; exit 1

clean:
	rm -rf $(BUILD_DIR) .build
