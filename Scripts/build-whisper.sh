#!/bin/zsh
# Builds whisper.cpp into Packages/SpeechModels/DaydreamWhisper.xcframework, which is checked in,
# so neither CI nor Xcode Cloud has to build it. Run it again to move to another version of
# whisper.cpp, then commit the framework.
#
# Usage: Scripts/build-whisper.sh        (needs cmake: brew install cmake)
#
# The framework is dynamic and exports only the four functions of WhisperShim/DaydreamWhisper.h.
# Its copy of ggml stays inside it: transcribe.cpp's framework, in the app as well, exports a
# ggml of another version, and neither may bind to the other's. Apple silicon gets Metal; Intel
# Macs run on the CPU, as transcribe.cpp does there.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="v1.9.6"
PACKAGE="Packages/SpeechModels"
NAME="DaydreamWhisper"
OUT="$PACKAGE/$NAME.xcframework"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp "$WORK/src"
printf '_dw_open\n_dw_close\n_dw_transcribe\n_dw_free_text\n' > "$WORK/exports.txt"

slices=()
for arch in arm64 x86_64; do
    metal=OFF; [[ "$arch" == arm64 ]] && metal=ON
    cmake -S "$WORK/src" -B "$WORK/build-$arch" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
        -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF \
        -DWHISPER_BUILD_SERVER=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_BLAS=ON \
        -DGGML_METAL="$metal" -DGGML_METAL_EMBED_LIBRARY=ON > "$WORK/cmake-$arch.log"
    cmake --build "$WORK/build-$arch" --config Release -j > "$WORK/build-$arch.log"

    clang -c -O2 -arch "$arch" -mmacosx-version-min=26.0 -I"$WORK/src/include" -I"$WORK/src/ggml/include" \
        "$PACKAGE/WhisperShim/$NAME.c" -o "$WORK/shim-$arch.o"
    clang++ -dynamiclib -arch "$arch" -mmacosx-version-min=26.0 -o "$WORK/$NAME-$arch" \
        "$WORK/shim-$arch.o" $(find "$WORK/build-$arch" -name '*.a') \
        -install_name "@rpath/$NAME.framework/Versions/A/$NAME" \
        -Wl,-exported_symbols_list,"$WORK/exports.txt" -Wl,-dead_strip \
        -framework Foundation -framework Metal -framework MetalKit -framework Accelerate
    slices+=("$WORK/$NAME-$arch")
done

# A macOS framework, versioned as macOS expects.
FRAMEWORK="$WORK/$NAME.framework"
mkdir -p "$FRAMEWORK/Versions/A/Headers" "$FRAMEWORK/Versions/A/Modules" "$FRAMEWORK/Versions/A/Resources"
lipo -create "${slices[@]}" -output "$FRAMEWORK/Versions/A/$NAME"
cp "$PACKAGE/WhisperShim/$NAME.h" "$FRAMEWORK/Versions/A/Headers/"
cat > "$FRAMEWORK/Versions/A/Modules/module.modulemap" <<EOF
framework module $NAME {
    umbrella header "$NAME.h"
    export *
}
EOF
cat > "$FRAMEWORK/Versions/A/Resources/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>app.daydream.whisper</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>${VERSION#v}</string>
    <key>CFBundleVersion</key><string>${VERSION#v}</string>
    <key>MinimumOSVersion</key><string>26.0</string>
</dict>
</plist>
EOF
ln -s A "$FRAMEWORK/Versions/Current"
for item in "$NAME" Headers Modules Resources; do ln -s "Versions/Current/$item" "$FRAMEWORK/$item"; done
cp "$WORK/src/LICENSE" "$FRAMEWORK/Versions/A/Resources/LICENSE-whisper.cpp"

rm -rf "$OUT"
xcodebuild -create-xcframework -framework "$FRAMEWORK" -output "$OUT" > /dev/null
echo "Built $OUT from whisper.cpp $VERSION ($(du -sh "$OUT" | cut -f1))"
