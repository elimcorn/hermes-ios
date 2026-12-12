.PHONY: project test ipa clean

project:
	xcodegen generate

DEST ?= platform=iOS Simulator,name=iPhone 16

test: project
	xcodebuild test -project HermesPanel.xcodeproj -scheme HermesPanel \
	  -sdk iphonesimulator -destination '$(DEST)' \
	  -derivedDataPath build

ipa: project
	xcodebuild -project HermesPanel.xcodeproj -scheme HermesPanel \
	  -configuration Release -sdk iphoneos -derivedDataPath build \
	  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
	./scripts/build-ipa.sh build

clean:
	rm -rf build dist Payload HermesPanel.xcodeproj
