SWIFTC ?= xcrun swiftc
SWIFTFLAGS ?= -O
TARGET := arm64-apple-macosx13.0
FLAGS := -swift-version 5 -parse-as-library -target $(TARGET)
SOURCES := $(sort $(wildcard Sources/*.swift))
BUILD := build
APP := $(BUILD)/ScreenCtl.app
CONTENTS := $(APP)/Contents
ICON := $(BUILD)/AppIcon.iconset
APPLICATIONS ?= $(HOME)/Applications
INSTALLED := $(APPLICATIONS)/ScreenCtl.app
SIGN_IDENTITY ?= -

.PHONY: build app install install-app uninstall test test-switch

build: app

app: $(CONTENTS)/MacOS/ScreenCtl $(CONTENTS)/Info.plist $(CONTENTS)/Resources/AppIcon.icns
	codesign --force --sign "$(SIGN_IDENTITY)" "$(APP)"
	codesign --verify --strict "$(APP)"

$(CONTENTS)/MacOS/ScreenCtl: $(SOURCES) Makefile
	mkdir -p "$(CONTENTS)/MacOS"
	$(SWIFTC) $(FLAGS) $(SWIFTFLAGS) $(SOURCES) -o "$@"

$(CONTENTS)/Info.plist: Resources/Info.plist
	plutil -lint "$<"
	mkdir -p "$(CONTENTS)"
	install -m 644 "$<" "$@"

$(CONTENTS)/Resources/AppIcon.icns: Tools/AppIcon.swift Makefile
	mkdir -p "$(ICON)" "$(CONTENTS)/Resources"
	$(SWIFTC) $(FLAGS) "$<" -o "$(BUILD)/AppIcon"
	"$(BUILD)/AppIcon" "$(ICON)"
	iconutil --convert icns --output "$@" "$(ICON)"

install: install-app

# Replacing the running bundle could strand the current session without its restore task.
.PHONY: check-closed
check-closed:
	@if pgrep -u "$$(id -u)" -x ScreenCtl >/dev/null; then \
		echo "请从菜单栏安全退出 ScreenCtl 后再更新或卸载。" >&2; exit 1; \
	fi

install-app: check-closed app
	mkdir -p "$(APPLICATIONS)"
	@if [ -L "$(INSTALLED)" ] || { [ -e "$(INSTALLED)" ] && \
		[ "$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$(INSTALLED)/Contents/Info.plist")" != "com.keeso.ScreenCtl" ]; }; then \
		echo "目标不是 ScreenCtl，已取消安装。" >&2; exit 1; \
	fi
	ditto "$(APP)" "$(INSTALLED)"
	codesign --verify --strict "$(INSTALLED)"

uninstall: check-closed
	@test ! -L "$(INSTALLED)" && test "$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$(INSTALLED)/Contents/Info.plist")" = "com.keeso.ScreenCtl"
	@test ! -e "$(HOME)/.Trash/ScreenCtl.app" || { echo "废纸篓内已有同名项目，请手动移除应用。" >&2; exit 1; }
	mv -n "$(INSTALLED)" "$(HOME)/.Trash/"

test: $(BUILD)/ScreenPolicyTests test-switch
	"$(BUILD)/ScreenPolicyTests"

$(BUILD)/ScreenPolicyTests: Sources/ScreenPolicy.swift Tests/ScreenPolicyTests.swift Makefile
	mkdir -p "$(BUILD)"
	$(SWIFTC) $(FLAGS) $(filter %.swift,$^) -o "$@"

test-switch: $(BUILD)/BuiltinDisplaySwitchTests
	"$(BUILD)/BuiltinDisplaySwitchTests"

$(BUILD)/BuiltinDisplaySwitchTests: Sources/BuiltinDisplaySwitch.swift Tests/BuiltinDisplaySwitchTests.swift Makefile
	mkdir -p "$(BUILD)"
	$(SWIFTC) $(FLAGS) $(filter %.swift,$^) -o "$@"
