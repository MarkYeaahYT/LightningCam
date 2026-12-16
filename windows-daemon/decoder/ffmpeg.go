package decoder

import (
	"context"
	"fmt"
	"io"
	"os/exec"
	"sync"
)

// StreamH264ToBGR24 spawns a low-latency FFmpeg subprocess that decodes raw H.264 Annex-B
// from input into fixed-size BGR24 frames on outFrames. Drops frames if the consumer lags.
func StreamH264ToBGR24(
	ctx context.Context,
	ffmpegPath string,
	input io.Reader,
	width int,
	height int,
	outFrames chan<- []byte,
) error {
	scaleFilter := fmt.Sprintf("scale=%d:%d", width, height)
	cmd := exec.CommandContext(
		ctx,
		ffmpegPath,
		"-hide_banner",
		"-loglevel", "error",
		"-fflags", "nobuffer",
		"-flags", "low_delay",
		"-probesize", "32",
		"-analyzeduration", "0",
		"-f", "h264",
		"-i", "pipe:0",
		"-vf", scaleFilter,
		"-f", "rawvideo",
		"-pix_fmt", "bgr24",
		"pipe:1",
	)

	stdin, err := cmd.StdinPipe()
	if err != nil {
		return fmt.Errorf("gagal membuka stdin ffmpeg: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return fmt.Errorf("gagal membuka stdout ffmpeg: %w", err)
	}

	if err := cmd.Start(); err != nil {
		return fmt.Errorf("gagal menjalankan ffmpeg (%s): %w", ffmpegPath, err)
	}

	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		defer stdin.Close()
		_, _ = io.Copy(stdin, input)
	}()

	frameSize := width * height * 3
	var readErr error
	for {
		buf := make([]byte, frameSize)
		_, err := io.ReadFull(stdout, buf)
		if err != nil {
			readErr = err
			break
		}

		// Non-blocking send: drop frame if virtual camera writer is behind
		select {
		case outFrames <- buf:
		default:
		}
	}

	_ = cmd.Process.Kill()
	_ = cmd.Wait()
	wg.Wait()

	if readErr == io.EOF || readErr == io.ErrUnexpectedEOF {
		return nil
	}
	return readErr
}
