---
name: usb-stream-test
description: >-
  Use this skill when testing the iPhone USB H.264 stream locally on macOS via
  iproxy and ffplay, or when troubleshooting USB connection, latency, or frame
  decoding issues between iPhone 7 Plus and the host PC.
---

# USB Stream Testing & Troubleshooting

## Local Mac USB Test
Run from `iphone-usb-webcam/`:
```bash
./scripts/test_stream_mac.sh
```
This forwards `localhost:8888` to iPhone port `8888` via `iproxy` and opens the raw H.264 Annex-B stream in `ffplay` with low-latency flags.

## Pre-Flight Checklist
1. **Dependencies:** `brew install libimobiledevice ffmpeg` (`iproxy` and `ffplay` must be in `PATH`).
2. **USB Trust:** Connect iPhone 7 Plus via Lightning USB cable and tap **Trust This Computer** on the iPhone.
3. **iOS App Active:** Launch the iOS app and verify the status pill shows `USB Listening :8888` (amber) or `LIVE` (green).

## Troubleshooting
- **`iproxy` exits immediately / no device found:** Re-plug the Lightning cable, unlock the iPhone, and confirm `idevice_id -l` lists the device UDID.
- **Black screen or delayed start in `ffplay` / `iphonecam.exe`:** The decoder is waiting for an IDR keyframe with SPS+PPS. Wait 1 second (GOP = 1s) or verify `CameraStreamer.swift` sets `forceNextKeyframe = true` on new `NWConnection` `.ready`.
- **High latency / stuttering:** Confirm Wi-Fi is off, `AllowFrameReordering` is `false`, and non-keyframe dropping is active on both iOS (`pendingWrites > 4`) and Go (`decoder/ffmpeg.go`).
- **Thermal throttling at 4K 30fps:** Enable the screen dim button (moon icon) in `CameraViewController` or switch to `1080p 60`.
