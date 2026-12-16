# iPhone USB Webcam (`iphone-usb-webcam`)

Monorepo untuk mengubah **iPhone 7 Plus (iOS 15)** menjadi webcam resolusi tinggi (**1080p 60fps / 4K 30fps**) untuk PC Windows menggunakan koneksi kabel USB murni (tanpa Wi-Fi) melalui `usbmuxd`.

## Struktur Proyek

```text
iphone-usb-webcam/
├── ios-app/                  # Aplikasi iOS (Swift 5, Target iOS 15.0)
│   ├── project.yml           # Konfigurasi XcodeGen
│   ├── Info.plist            # Mencakup NSCameraUsageDescription
│   └── Sources/
│       ├── AppDelegate.swift
│       ├── SceneDelegate.swift
│       ├── CameraStreamer.swift       # Engine AVFoundation + VideoToolbox + NWListener
│       └── CameraViewController.swift # UI Preview + Kontrol Manual Lensa/Fokus/Resolusi
├── windows-daemon/           # Go daemon Windows (usbmuxd :27015 -> FFmpeg -> softcam.dll)
│   ├── go.mod
│   ├── main.go
│   ├── build_windows.bat
│   ├── usbmux/
│   ├── decoder/
│   ├── vcam/
│   └── README.md
└── scripts/
    └── test_stream_mac.sh    # Skrip uji coba lokal di Mac via iproxy (:8888) + ffplay
```

## Cara Build iOS App di Mac

1. Install XcodeGen (jika belum):
   ```bash
   brew install xcodegen
   ```
2. Generate `.xcodeproj` dan buka di Xcode:
   ```bash
   cd ios-app
   xcodegen generate
   open IPhoneUSBWebcam.xcodeproj
   ```
3. Pilih Development Team Anda di tab **Signing & Capabilities**, hubungkan iPhone 7 Plus via kabel USB, lalu **Run** (`Cmd+R`).

## Uji Coba Stream Lokal di Mac (USB Only)

Pastikan `libimobiledevice` dan `ffmpeg` sudah terpasang (`brew install libimobiledevice ffmpeg`), lalu jalankan:

```bash
./scripts/test_stream_mac.sh
```
