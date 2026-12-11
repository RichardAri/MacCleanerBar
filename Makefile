.PHONY: all build test dump clean release release-assets

APP_NAME := MacCleanerBar
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
ZIP := dist/$(APP_NAME)-$(VERSION).zip

all: build

build:
	./scripts/build_menubar.sh

test:
	./scripts/test.sh

dump:
	dist/MacCleanerBar.app/Contents/MacOS/MacCleanerBar --dump-inicio

# Compila y deja el zip listo para subir a GitHub Releases.
release: build release-assets
	@echo "==> Listo: $(ZIP)"
	@echo "    Súbelo a GitHub: gh release create v$(VERSION) $(ZIP)"

release-assets:
	cd dist && ditto -c -k --sequesterRsrc --keepParent $(APP_NAME).app $(APP_NAME)-$(VERSION).zip

clean:
	rm -rf .build dist
