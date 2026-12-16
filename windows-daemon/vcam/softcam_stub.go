//go:build !windows

package vcam

import "fmt"

type Softcam struct{}

func NewSoftcam(dllPath string, width, height int, fps float32) (*Softcam, error) {
	return nil, fmt.Errorf("softcam virtual camera hanya didukung di Windows")
}

func (s *Softcam) SendFrame(bgr24 []byte) error {
	return fmt.Errorf("softcam virtual camera hanya didukung di Windows")
}

func (s *Softcam) Close() {}
