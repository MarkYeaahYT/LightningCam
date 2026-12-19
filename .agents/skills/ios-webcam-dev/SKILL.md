---
name: ios-webcam-dev
description: >-
  Use this skill when modifying, type-checking, generating the Xcode project, or
  debugging the iOS Swift 5 companion app in ios-app/ (AVFoundation, VideoToolbox
  H.264 Annex-B, NWListener on port 8888, lens switching, or manual Focus/ISO/WB/thermal controls).
---

# iOS Webcam App Development (`ios-app/`)

## Key Architecture & Invariants
- **Deployment Target:** iOS 15.0, Swift 5, no Storyboard (`SceneDelegate.swift` sets `CameraViewController` as root).
- **Streaming Port:** `NWListener` listens on TCP port **`8888`** with `tcpOptions.noDelay = true`.
- **H.264 Bitstream Format:** VideoToolbox `VTCompressionSession` outputs AVCC 4-byte length-prefixed NALUs. `CameraStreamer.swift` MUST convert every sample buffer to **raw H.264 Annex-B** (`0x00 0x00 0x00 0x01`) and prepend **SPS & PPS** on every keyframe/IDR.
- **Zero-Latency Encoding:** Keep `kVTCompressionPropertyKey_AllowFrameReordering = false` (no B-frames) and `RealTime = true`.
- **Front Camera Fallback:** iPhone 7 Plus front camera does not support 4K30 or 1080p60; `selectBestFormat` must gracefully fall back to the highest supported format/FPS.
- **Thermal Management:** `SceneDelegate` keeps `isIdleTimerDisabled = true` and restores screen brightness on resign active; `CameraViewController` supports dimming to `0.05`.

## Verification Commands
Run from `iphone-usb-webcam/`:

1. **Type-check Swift sources against iOS 15 SDK:**
   ```bash
   xcrun --sdk iphoneos swiftc -typecheck -module-cache-path /tmp/swift-module-cache -target arm64-apple-ios15.0 ios-app/Sources/*.swift
   ```
2. **Validate `Info.plist`:**
   ```bash
   plutil -lint ios-app/Info.plist
   ```
3. **Generate `.xcodeproj` (when `xcodegen` is installed):**
   ```bash
   cd ios-app && xcodegen generate
   ```
