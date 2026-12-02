export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer

APP := dist/Starr.app

.PHONY: build test app run tunnel clean

build:
	swift build -c release --product Starr

test:
	swift test

app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Frameworks $(APP)/Contents/Resources
	cp .build/release/Starr $(APP)/Contents/MacOS/Starr
	cp Resources/Info.plist $(APP)/Contents/Info.plist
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
