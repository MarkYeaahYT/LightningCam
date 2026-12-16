package main

import (
	"context"
	"flag"
	"log"
	"os"
	"os/signal"
	"syscall"
	"time"

	"iphone-usb-cam/decoder"
	"iphone-usb-cam/usbmux"
	"iphone-usb-cam/vcam"
)

func main() {
	usbmuxAddr := flag.String("usbmux", "127.0.0.1:27015", "Alamat TCP usbmuxd Windows (Apple Mobile Device Service)")
	devicePort := flag.Int("port", 8888, "Port TCP aplikasi iOS di iPhone")
	width := flag.Int("width", 1920, "Lebar output Virtual Camera (1920 untuk 1080p, 3840 untuk 4K)")
	height := flag.Int("height", 1080, "Tinggi output Virtual Camera (1080 untuk 1080p, 2160 untuk 4K)")
	fps := flag.Float64("fps", 60, "Target FPS Virtual Camera (60 untuk 1080p, 30 untuk 4K)")
	ffmpegPath := flag.String("ffmpeg", "ffmpeg", "Path ke binary ffmpeg.exe")
	dllPath := flag.String("dll", "softcam.dll", "Path ke softcam.dll")
	flag.Parse()

	log.SetFlags(log.Ltime)
	log.Printf("iPhone USB Webcam Bridge | Output: %dx%d @ %.0ffps | USB Port: :%d", *width, *height, *fps, *devicePort)

	cam, err := vcam.NewSoftcam(*dllPath, *width, *height, float32(*fps))
	if err != nil {
		log.Fatalf("Gagal inisialisasi Virtual Camera: %v", err)
	}
	defer cam.Close()
	log.Printf("Virtual Camera siap (%s)", *dllPath)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	frames := make(chan []byte, 2)
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case frame := <-frames:
				if err := cam.SendFrame(frame); err != nil {
					log.Printf("Peringatan SendFrame: %v", err)
				}
			}
		}
	}()

	for {
		if ctx.Err() != nil {
			log.Println("Menutup daemon...")
			return
		}

		conn, deviceID, err := usbmux.ConnectUSBDevice(*usbmuxAddr, uint16(*devicePort), 3*time.Second)
		if err != nil {
			log.Printf("Menunggu koneksi USB iPhone: %v", err)
			select {
			case <-ctx.Done():
				return
			case <-time.After(1500 * time.Millisecond):
				continue
			}
		}

		log.Printf("Terhubung ke iPhone (DeviceID=%d) via USB! Memulai dekoder H.264...", deviceID)

		// Close TCP socket if context is cancelled so io.Copy unblocks immediately
		doneWatch := make(chan struct{})
		go func() {
			select {
			case <-ctx.Done():
				_ = conn.Close()
			case <-doneWatch:
			}
		}()

		err = decoder.StreamH264ToBGR24(ctx, *ffmpegPath, conn, *width, *height, frames)
		close(doneWatch)
		_ = conn.Close()

		if ctx.Err() != nil {
			log.Println("Daemon dihentikan.")
			return
		}
		if err != nil {
			log.Printf("Stream terputus (%v). Menghubungkan ulang...", err)
		} else {
			log.Println("Stream berakhir. Menunggu koneksi ulang...")
		}

		select {
		case <-ctx.Done():
			return
		case <-time.After(1 * time.Second):
		}
	}
}
