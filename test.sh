#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="${SWIFT_MODULECACHE_PATH:-$PWD/build/ModuleCache}"
mkdir -p "$cache"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/test-voice" "$tmp/test-controller" "$tmp/test-adapters" "$tmp/test-nods" "$tmp/test-stems" "$tmp/test-progress"; rmdir "$tmp"' EXIT
flags=(-swift-version 5 -module-cache-path "$cache" -target "$(uname -m)-apple-macosx26.0" -O)
swiftc "${flags[@]}" Sources/Voice.swift Sources/Cues.swift Sources/StemRouter.swift Sources/BluetoothEventMonitor.swift Sources/AutoReclaim.swift Sources/NodStop.swift Sources/BluetoothMute.swift Sources/AudioDucking.swift Sources/ShortcutPreset.swift Sources/AppDictation.swift Sources/MicButton.swift Tests/main.swift -o "$tmp/test-voice"
"$tmp/test-voice"
swiftc "${flags[@]}" Sources/{Voice,StemRouter,SingleSqueeze,AudioDucking,MicButton,MacMicrophone,VoiceInput,CallAudioCue,AirPodsReturn,AirPodsOffer,AppDictation,Controller,PanelStatus}.swift Tests/Controller/main.swift -o "$tmp/test-controller"
"$tmp/test-controller"
swiftc "${flags[@]}" Sources/{Skydive,SkydivePanel,AppWindow,Voice,StemInput,StemRouter,SingleSqueeze,BluetoothEventMonitor,AutoReclaim,AirPodsReturn,UpdateFeed,AirPodsPrompt}.swift Tests/Adapters/main.swift -o "$tmp/test-adapters"
"$tmp/test-adapters"
swiftc "${flags[@]}" Sources/NodStop.swift Tests/Motion/main.swift -o "$tmp/test-nods"
"$tmp/test-nods"
swiftc "${flags[@]}" Tools/StemProbe/{StemReport,PacketLog,LogProbe}.swift Tests/StemProbe/*.swift -o "$tmp/test-stems"
"$tmp/test-stems"
swiftc "${flags[@]}" Tools/ProgressProbe/Activity.swift Tests/ProgressProbe/main.swift -o "$tmp/test-progress"
"$tmp/test-progress"
