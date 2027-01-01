#!/bin/zsh -f
# The offline checks do not launch the editing app, Lightroom, oMLX or Codex.
set -eu
cd "$(dirname "$0")"
mkdir -p build
cache="${TMPDIR:-/tmp}"
cache="${cache%/}/guangyu-swift-modules-$UID"
mkdir -p "$cache"
archive="Tests/Vendor/lua-5.1.5.tar.gz"
expected="2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333"
printf '%s  %s\n' "$expected" "$archive" | /usr/bin/shasum -a 256 -c -
if [[ ! -x build/lua-5.1.5/src/lua || ! -x build/lua-5.1.5/src/luac ]]; then
  /usr/bin/tar -xzf "$archive" -C build
  /usr/bin/make -s -C build/lua-5.1.5/src -j4 generic CC=clang
fi
build/lua-5.1.5/src/luac -p Plugin/Guangyu.lrplugin/*.lua Tests/*.lua
build/lua-5.1.5/src/lua Tests/BridgeTests.lua
build/lua-5.1.5/src/lua Tests/DeskTests.lua
build/lua-5.1.5/src/lua Tests/ForegroundTests.lua
build/lua-5.1.5/src/lua Tests/OutputTests.lua
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" App/Engine.swift App/Inference.swift App/LocalAccess.swift \
  App/ModelReply.swift Tests/ModelReplyTests.swift -o build/ModelReplyTests
build/ModelReplyTests
build/lua-5.1.5/src/lua Tests/CullBridgeTests.lua
sources=(App/*.swift)
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" "${(@)sources:#App/Main.swift}" Tests/SampleSheet.swift Tests/CullTests.swift -o build/CullTests
build/CullTests
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" "${(@)sources:#App/Main.swift}" Tests/SampleSheet.swift Tests/DeskFlow.swift -o build/DeskFlow
build/DeskFlow
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" "${(@)sources:#App/Main.swift}" Tests/SampleSheet.swift Tests/AssistantTests.swift -o build/AssistantTests
build/AssistantTests

xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" "${(@)sources:#App/Main.swift}" Tests/SampleSheet.swift Tests/CullWorkspace.swift -o build/CullWorkspace
build/CullWorkspace

xcrun swiftc -D MOCK_CLOUD -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -module-cache-path "$cache" "${(@)sources:#App/Main.swift}" Tests/SampleSheet.swift Tests/SelectionTests.swift -o build/SelectionTests
build/SelectionTests
