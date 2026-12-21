# OpenTablet — Makefile для сборки на macOS.
# Требуется: Xcode 15+, XcodeGen (brew install xcodegen).

SCHEME   := OpenTablet
SIM      := platform=iOS Simulator,name=iPhone 13 mini
BUILD    := build

.PHONY: generate build ipa test clean run-sim

## Сгенерировать .xcodeproj из project.yml
generate:
	xcodegen generate

## Сборка в симуляторе (быстрая проверка)
build: generate
	xcodebuild -scheme $(SCHEME) -destination '$(SIM)' \
		-derivedDataPath $(BUILD)/DerivedData build

## IPA в build/OpenTablet.ipa (см. build.sh для подписи)
ipa: generate
	./build.sh

## Тесты на симуляторе iPhone 13 mini
test: generate
	xcodebuild test -scheme $(SCHEME) -destination '$(SIM)' \
		-derivedDataPath $(BUILD)/DerivedData

## Запустить в симуляторе
run-sim: build
	xcrun simctl boot "iPhone 13 mini" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install booted $(BUILD)/DerivedData/Build/Products/Release-iphonesimulator/OpenTablet.app

clean:
	rm -rf $(BUILD) OpenTablet.xcodeproj
