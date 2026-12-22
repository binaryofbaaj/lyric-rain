SWIFTC ?= xcrun swiftc
PREFIX ?= $(HOME)/.local
export MACOSX_DEPLOYMENT_TARGET = 13.0
COMMON = -swift-version 5 -O -parse-as-library -module-cache-path .build/module-cache
SOURCES := $(wildcard Sources/*.swift)

.build/lyric-rain: $(SOURCES) Makefile
	@mkdir -p .build
	$(SWIFTC) -target $(shell uname -m)-apple-macosx$(MACOSX_DEPLOYMENT_TARGET) $(COMMON) $(SOURCES) -o $@

# One binary for Apple Silicon and Intel Macs, packaged as the installer expects.
.PHONY: dist install uninstall
dist: $(SOURCES) Makefile
	@mkdir -p .build/universal
	$(SWIFTC) -target arm64-apple-macosx$(MACOSX_DEPLOYMENT_TARGET) $(COMMON) $(SOURCES) -o .build/universal/lyric-rain-arm64
	$(SWIFTC) -target x86_64-apple-macosx$(MACOSX_DEPLOYMENT_TARGET) $(COMMON) $(SOURCES) -o .build/universal/lyric-rain-x86_64
	lipo -create .build/universal/lyric-rain-arm64 .build/universal/lyric-rain-x86_64 -output .build/universal/lyric-rain
	codesign --force --sign - .build/universal/lyric-rain
	@rm -rf dist && mkdir -p dist/lyric-rain/bin && cp .build/universal/lyric-rain dist/lyric-rain/bin/
	tar -czf dist/lyric-rain-macos.tar.gz -C dist lyric-rain
	@shasum -a 256 dist/lyric-rain-macos.tar.gz

install: .build/lyric-rain
	mkdir -p "$(PREFIX)/bin"
	cp .build/lyric-rain "$(PREFIX)/bin/lyric-rain"
	@echo "Installed: $(PREFIX)/bin/lyric-rain"

uninstall:
	rm -f "$(PREFIX)/bin/lyric-rain"
