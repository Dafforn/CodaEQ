# macOS + Xcode 构建（正式构建走这条）
SDK ?= $(shell xcrun --sdk iphoneos --show-sdk-path)
TARGET := arm64-apple-ios16.2
BUILD := build

all: $(BUILD)/CodaEQ.dylib

$(BUILD)/CodaEQ.dylib: CodaEQ.m
	mkdir -p $(BUILD)
	clang -target $(TARGET) -isysroot $(SDK) -fobjc-arc -O2 -Wall \
		-dynamiclib \
		-framework Foundation -framework UIKit \
		-framework AVFoundation -framework QuartzCore \
		-install_name @rpath/CodaEQ.dylib \
		-o $@ $<

clean:
	rm -rf $(BUILD)
