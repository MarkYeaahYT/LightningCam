//go:build windows

package vcam

import (
	"fmt"
	"math"
	"syscall"
	"unsafe"
)

type Softcam struct {
	dll           *syscall.LazyDLL
	procCreate    *syscall.LazyProc
	procSendFrame *syscall.LazyProc
	procDelete    *syscall.LazyProc
	handle        uintptr
	frameSize     int
}

func NewSoftcam(dllPath string, width, height int, fps float32) (*Softcam, error) {
	dll := syscall.NewLazyDLL(dllPath)
	if err := dll.Load(); err != nil {
		return nil, fmt.Errorf("gagal memuat %s: %w (pastikan softcam.dll sudah diregistrasi dengan regsvr32)", dllPath, err)
	}

	procCreate := dll.NewProc("scCreateCamera")
	procSendFrame := dll.NewProc("scSendFrame")
	procDelete := dll.NewProc("scDeleteCamera")

	handle, _, callErr := procCreate.Call(
		uintptr(int32(width)),
		uintptr(int32(height)),
		uintptr(math.Float32bits(fps)),
	)
	if handle == 0 {
		return nil, fmt.Errorf("scCreateCamera gagal: %v", callErr)
	}

	return &Softcam{
		dll:           dll,
		procCreate:    procCreate,
		procSendFrame: procSendFrame,
		procDelete:    procDelete,
		handle:        handle,
		frameSize:     width * height * 3,
	}, nil
}

func (s *Softcam) SendFrame(bgr24 []byte) error {
	if s.handle == 0 {
		return fmt.Errorf("virtual camera belum diinisialisasi")
	}
	if len(bgr24) < s.frameSize {
		return fmt.Errorf("ukuran frame tidak sesuai: dapat %d, butuh %d", len(bgr24), s.frameSize)
	}
	_, _, _ = s.procSendFrame.Call(s.handle, uintptr(unsafe.Pointer(&bgr24[0])))
	return nil
}

func (s *Softcam) Close() {
	if s.handle != 0 {
		_, _, _ = s.procDelete.Call(s.handle)
		s.handle = 0
	}
}
