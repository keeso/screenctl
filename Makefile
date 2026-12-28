SWIFTC ?= swiftc
SWIFTFLAGS ?= -O
PREFIX ?= /usr/local
BINDIR := $(PREFIX)/bin
TARGET := screenctl
SOURCE := screenctl.swift

.PHONY: build install uninstall

build: $(TARGET)

$(TARGET): $(SOURCE)
	$(SWIFTC) $(SWIFTFLAGS) $(SOURCE) -o $(TARGET)

install: build
	install -d "$(BINDIR)"
	install -m 755 "$(TARGET)" "$(BINDIR)/$(TARGET)"

uninstall:
	rm -f "$(BINDIR)/$(TARGET)"
