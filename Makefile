# SyncFoldersMac build & install commands.
#
#   make build          — debug build (binary in .build/debug/)
#   make release        — release build (binary in .build/release/)
#   make bundle         — produce dist/SyncFoldersMac.app
#   make install        — copy SyncFoldersMac.app to ~/Applications/
#   make run            — bundle + launch the app (foreground; ⌃C to stop)
#   make enable-login   — install LaunchAgent so the app starts at login
#   make disable-login  — uninstall the LaunchAgent
#   make clean          — remove .build/ and dist/

APP_NAME      := SyncFoldersMac
BUNDLE_ID     := biz.starboard.sync-folders-mac
DIST_DIR      := dist
APP_BUNDLE    := $(DIST_DIR)/$(APP_NAME).app
INSTALL_DIR   := $(HOME)/Applications
LAUNCH_AGENT  := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist

.PHONY: build release bundle install run enable-login disable-login clean

build:
	swift build

release:
	swift build -c release

bundle: release
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	@cp .build/release/$(APP_NAME) "$(APP_BUNDLE)/Contents/MacOS/"
	@cp Resources/Info.plist "$(APP_BUNDLE)/Contents/"
	@xattr -dr com.apple.quarantine "$(APP_BUNDLE)" 2>/dev/null || true
	@echo "Built $(APP_BUNDLE)"

install: bundle
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/"
	@echo "Installed to $(INSTALL_DIR)/$(APP_NAME).app"

run: bundle
	"$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"

enable-login: install
	@mkdir -p "$(HOME)/Library/LaunchAgents"
	@printf '%s\n' \
	  '<?xml version="1.0" encoding="UTF-8"?>' \
	  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
	  '<plist version="1.0"><dict>' \
	  '  <key>Label</key><string>$(BUNDLE_ID)</string>' \
	  '  <key>ProgramArguments</key>' \
	  '  <array><string>$(INSTALL_DIR)/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)</string></array>' \
	  '  <key>RunAtLoad</key><true/>' \
	  '  <key>KeepAlive</key><true/>' \
	  '  <key>StandardOutPath</key><string>$(HOME)/Library/Logs/$(APP_NAME).log</string>' \
	  '  <key>StandardErrorPath</key><string>$(HOME)/Library/Logs/$(APP_NAME).log</string>' \
	  '</dict></plist>' \
	  > "$(LAUNCH_AGENT)"
	@launchctl bootout gui/$$(id -u) "$(LAUNCH_AGENT)" 2>/dev/null || true
	@launchctl bootstrap gui/$$(id -u) "$(LAUNCH_AGENT)"
	@echo "Enabled login item: $(LAUNCH_AGENT)"

disable-login:
	@launchctl bootout gui/$$(id -u) "$(LAUNCH_AGENT)" 2>/dev/null || true
	@rm -f "$(LAUNCH_AGENT)"
	@echo "Disabled login item."

clean:
	rm -rf .build $(DIST_DIR)
