DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

APP := dist/Starr.app
ICON := Resources/AppIcon.icns
ICON_MASTER := Resources/AppIcon-1024.png

.PHONY: build test app run tunnel clean

build:
	swift build -c release --product Starr

$(ICON): $(ICON_MASTER)
	rm -rf .build/AppIcon.iconset
	mkdir -p .build/AppIcon.iconset
	sips -z 16 16 $< --out .build/AppIcon.iconset/icon_16x16.png
	sips -z 32 32 $< --out .build/AppIcon.iconset/icon_16x16@2x.png
	sips -z 32 32 $< --out .build/AppIcon.iconset/icon_32x32.png
	sips -z 64 64 $< --out .build/AppIcon.iconset/icon_32x32@2x.png
	sips -z 128 128 $< --out .build/AppIcon.iconset/icon_128x128.png
	sips -z 256 256 $< --out .build/AppIcon.iconset/icon_128x128@2x.png
	sips -z 256 256 $< --out .build/AppIcon.iconset/icon_256x256.png
	sips -z 512 512 $< --out .build/AppIcon.iconset/icon_256x256@2x.png
	sips -z 512 512 $< --out .build/AppIcon.iconset/icon_512x512.png
	sips -z 1024 1024 $< --out .build/AppIcon.iconset/icon_512x512@2x.png
	iconutil -c icns .build/AppIcon.iconset -o $@
	rm -rf .build/AppIcon.iconset

test:
	swift test

app: build $(ICON)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Frameworks $(APP)/Contents/Resources
	cp .build/release/Starr $(APP)/Contents/MacOS/Starr
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp $(ICON) $(APP)/Contents/Resources/AppIcon.icns
	printf 'APPL????' > $(APP)/Contents/PkgInfo
	cp -R .build/release/Aether*.framework $(APP)/Contents/Frameworks/
	cp -R .build/release/AetherEngine_AetherEngine.bundle $(APP)/Contents/Resources/
	install_name_tool -add_rpath @executable_path/../Frameworks $(APP)/Contents/MacOS/Starr 2>/dev/null || true
	chmod -R u+w $(APP)
	codesign --force --deep --sign - $(APP)

run: app
	open $(APP)

tunnel:
	ssh -N -o ExitOnForwardFailure=yes -L 18096:127.0.0.1:8096 server-remote

clean:
	rm -rf .build dist
