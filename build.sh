#!/bin/zsh
# build/HanYoung.app 을 만든다. 설치는 /Applications 로 복사하면 된다.
set -e
cd "${0:A:h}"
A=build/HanYoung.app
rm -rf "$A"; mkdir -p "$A/Contents/MacOS"
cp Info.plist "$A/Contents/"
swiftc -O -target arm64-apple-macosx14.0 main.swift -o "$A/Contents/MacOS/HanYoung"
codesign --force --sign - "$A"
echo "built $A"
