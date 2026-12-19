---
name: windows-daemon-dev
description: >-
  Use this skill when editing, cross-compiling, or debugging the Go Windows Bridge
  Daemon in windows-daemon/ (usbmuxd USB multiplexing on 127.0.0.1:27015, FFmpeg
  H.264-to-BGR24 decoding, or softcam.dll DirectShow virtual camera integration).
---

# Windows Go Daemon Development (`windows-daemon/`)

## Key Architecture & Invariants
- **Zero External Dependencies:** `go.mod` uses only the Go standard library (`net`, `encoding/binary`, `os/exec`, `syscall`) so it compiles offline on both macOS (cross-compile) and Windows.
- **usbmuxd Protocol (`usbmux/client.go`):**
  - Connects to Windows `usbmuxd` (Apple Mobile Device Service) at `127.0.0.1:27015`.
  - Uses binary 16-byte header (`Version=1`, `Request=8`) + XML plist (`ListDevices`, `Connect`).
  - `PortNumber` in the `Connect` plist MUST be encoded in **network byte order (big-endian)** (`htons(8888)` = `47138`).
- **FFmpeg Decoder (`decoder/ffmpeg.go`):**
  - Decodes raw H.264 Annex-B from `stdin` to `bgr24` rawvideo on `stdout` using `-fflags nobuffer -flags low_delay -probesize 32 -analyzeduration 0` and `-vf scale=W:H`.
  - Uses a bounded channel (`cap=2`) with non-blocking send to drop frames when the virtual camera consumer lags.
- **Virtual Camera (`vcam/softcam_windows.go` & `softcam_stub.go`):**
  - Uses build tags (`//go:build windows` and `//go:build !windows`).
  - Loads `softcam.dll` via `syscall.NewLazyDLL` (`scCreateCamera`, `scSendFrame`, `scDeleteCamera`), expecting `BGR24` frames (`width * height * 3` bytes).

## Verification Commands
Run from `iphone-usb-webcam/windows-daemon/`:

1. **Static analysis for Windows target:**
   ```bash
   GOOS=windows GOARCH=amd64 go vet ./...
   ```
2. **Cross-compile Windows binary (without leaving artifacts in repo):**
   ```bash
   GOOS=windows GOARCH=amd64 go build -ldflags="-s -w" -o /tmp/iphonecam.exe .
   ```
3. **Production build on Windows PC:**
   Run `build_windows.bat` (outputs `iphonecam.exe`). Ensure `regsvr32 softcam.dll` has been run as Administrator and `ffmpeg.exe` is in `PATH`.
