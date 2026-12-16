# Windows Go Daemon (`iphonecam.exe`)

Daemon Go single-binary untuk Windows yang menjembatani stream H.264 mentah dari iPhone 7 Plus melalui kabel USB (`usbmuxd` di `127.0.0.1:27015` -> port `8888` iPhone) ke **DirectShow Virtual Camera** (`softcam.dll`).

## Prasyarat di Windows PC
1. **Apple Mobile Device Service (`usbmuxd`)**: Terpasang otomatis saat menginstal **iTunes** atau aplikasi **Apple Devices** dari Microsoft Store. Pastikan service berjalan (`127.0.0.1:27015`).
2. **FFmpeg**: Pastikan `ffmpeg.exe` tersedia di `PATH` (misal via `winget install Gyan.FFmpeg`).
3. **Softcam Virtual Camera Driver**:
   - Unduh `softcam.dll` (64-bit) dari rilis `tshino/softcam`.
   - Buka Command Prompt **Administrator** dan registrasikan filter DirectShow:
     ```bat
     regsvr32 softcam.dll
     ```
   - Letakkan `softcam.dll` di folder yang sama dengan `iphonecam.exe` (atau arahkan via flag `-dll`).

## Cara Compile di Windows
```bat
build_windows.bat
```
Atau secara manual:
```bat
go build -ldflags="-s -w" -o iphonecam.exe .
```

## Cara Menjalankan
Mode default **1080p 60fps**:
```bat
iphonecam.exe
```

Mode **4K 30fps**:
```bat
iphonecam.exe -width 3840 -height 2160 -fps 30
```

Opsi lengkap (`iphonecam.exe -h`):
- `-usbmux` : Alamat `usbmuxd` (default `127.0.0.1:27015`)
- `-port`   : Port TCP di iPhone (default `8888`)
- `-width`  : Lebar frame output (default `1920`)
- `-height` : Tinggi frame output (default `1080`)
- `-fps`    : Target frame rate (default `60`)
- `-ffmpeg` : Path binary FFmpeg (default `ffmpeg`)
- `-dll`    : Path ke `softcam.dll` (default `softcam.dll`)
