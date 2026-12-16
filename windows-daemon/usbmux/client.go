package usbmux

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"regexp"
	"strconv"
	"time"
)

const (
	plistProtocolVersion = 1
	plistMessageType     = 8
)

var (
	ErrNoDeviceFound = errors.New("tidak ada iPhone yang terdeteksi via USB")
	deviceBlockRegex = regexp.MustCompile(`(?s)<dict>.*?<key>DeviceID</key>\s*<integer>(\d+)</integer>.*?</dict>`)
	resultNumRegex   = regexp.MustCompile(`<key>Number</key>\s*<integer>(\d+)</integer>`)
)

type header struct {
	Length  uint32
	Version uint32
	Request uint32
	Tag     uint32
}

// ConnectUSBDevice connects to Windows usbmuxd (127.0.0.1:27015), discovers the first
// USB-connected iOS device, and opens a raw TCP tunnel to devicePort on that iPhone.
func ConnectUSBDevice(usbmuxAddr string, devicePort uint16, dialTimeout time.Duration) (net.Conn, int, error) {
	deviceID, err := findFirstUSBDeviceID(usbmuxAddr, dialTimeout)
	if err != nil {
		return nil, 0, err
	}

	conn, err := net.DialTimeout("tcp", usbmuxAddr, dialTimeout)
	if err != nil {
		return nil, 0, fmt.Errorf("gagal terhubung ke usbmuxd (%s): %w", usbmuxAddr, err)
	}

	// usbmuxd expects PortNumber in network byte order (big-endian) encoded as integer.
	networkPort := ((devicePort & 0x00FF) << 8) | ((devicePort & 0xFF00) >> 8)
	connectPlist := fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>MessageType</key>
	<string>Connect</string>
	<key>ClientVersionString</key>
	<string>iphone-usb-cam</string>
	<key>ProgName</key>
	<string>iphone-usb-cam</string>
	<key>DeviceID</key>
	<integer>%d</integer>
	<key>PortNumber</key>
	<integer>%d</integer>
</dict>
</plist>`, deviceID, networkPort)

	_ = conn.SetDeadline(time.Now().Add(dialTimeout))
	if err := writePlistPacket(conn, 2, []byte(connectPlist)); err != nil {
		conn.Close()
		return nil, 0, fmt.Errorf("gagal mengirim Connect ke usbmuxd: %w", err)
	}

	respPayload, err := readPlistPacket(conn)
	if err != nil {
		conn.Close()
		return nil, 0, fmt.Errorf("gagal membaca respon Connect dari usbmuxd: %w", err)
	}
	_ = conn.SetDeadline(time.Time{})

	code, ok := parseResultNumber(respPayload)
	if !ok {
		conn.Close()
		return nil, 0, fmt.Errorf("respon Connect tidak valid: %s", string(respPayload))
	}
	if code != 0 {
		conn.Close()
		return nil, 0, fmt.Errorf("usbmuxd Connect ditolak (code=%d; pastikan app iOS sedang berjalan di port %d)", code, devicePort)
	}

	return conn, deviceID, nil
}

func findFirstUSBDeviceID(usbmuxAddr string, timeout time.Duration) (int, error) {
	conn, err := net.DialTimeout("tcp", usbmuxAddr, timeout)
	if err != nil {
		return 0, fmt.Errorf("gagal terhubung ke usbmuxd (%s): %w (pastikan Apple Mobile Device Service aktif)", usbmuxAddr, err)
	}
	defer conn.Close()

	_ = conn.SetDeadline(time.Now().Add(timeout))

	listPlist := `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>MessageType</key>
	<string>ListDevices</string>
	<key>ClientVersionString</key>
	<string>iphone-usb-cam</string>
	<key>ProgName</key>
	<string>iphone-usb-cam</string>
</dict>
</plist>`

	if err := writePlistPacket(conn, 1, []byte(listPlist)); err != nil {
		return 0, err
	}

	respPayload, err := readPlistPacket(conn)
	if err != nil {
		return 0, err
	}

	matches := deviceBlockRegex.FindAllSubmatch(respPayload, -1)
	for _, m := range matches {
		block := m[0]
		if bytes.Contains(block, []byte("<string>USB</string>")) {
			id, err := strconv.Atoi(string(m[1]))
			if err == nil {
				return id, nil
			}
		}
	}

	return 0, ErrNoDeviceFound
}

func writePlistPacket(w io.Writer, tag uint32, payload []byte) error {
	hdr := header{
		Length:  uint32(16 + len(payload)),
		Version: plistProtocolVersion,
		Request: plistMessageType,
		Tag:     tag,
	}
	if err := binary.Write(w, binary.LittleEndian, hdr); err != nil {
		return err
	}
	_, err := w.Write(payload)
	return err
}

func readPlistPacket(r io.Reader) ([]byte, error) {
	var hdr header
	if err := binary.Read(r, binary.LittleEndian, &hdr); err != nil {
		return nil, err
	}
	if hdr.Length < 16 || hdr.Length > 1024*1024 {
		return nil, fmt.Errorf("panjang paket usbmuxd tidak valid: %d", hdr.Length)
	}
	payload := make([]byte, hdr.Length-16)
	if _, err := io.ReadFull(r, payload); err != nil {
		return nil, err
	}
	return payload, nil
}

func parseResultNumber(payload []byte) (int, bool) {
	m := resultNumRegex.FindSubmatch(payload)
	if len(m) < 2 {
		return 0, false
	}
	n, err := strconv.Atoi(string(m[1]))
	if err != nil {
		return 0, false
	}
	return n, true
}
