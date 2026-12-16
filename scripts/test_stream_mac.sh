#!/usr/bin/env bash
set -euo pipefail

LOCAL_PORT="${1:-8888}"
DEVICE_PORT="${2:-8888}"

if ! command -v iproxy >/dev/null 2>&1; then
  echo "Error: 'iproxy' tidak ditemukan. Install dengan: brew install libimobiledevice"
  exit 1
fi

if ! command -v ffplay >/dev/null 2>&1; then
  echo "Error: 'ffplay' tidak ditemukan. Install dengan: brew install ffmpeg"
  exit 1
fi

echo "Menghubungkan tunnel USB (localhost:${LOCAL_PORT} -> iPhone:${DEVICE_PORT})..."
iproxy "${LOCAL_PORT}:${DEVICE_PORT}" >/tmp/iproxy_webcam.log 2>&1 &
IPROXY_PID=$!

cleanup() {
  echo ""
  echo "Menutup tunnel iproxy (PID ${IPROXY_PID})..."
  kill "${IPROXY_PID}" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

sleep 1

if ! kill -0 "${IPROXY_PID}" 2>/dev/null; then
  echo "Error: iproxy gagal berjalan. Pastikan iPhone terhubung via kabel USB dan sudah 'Trust This Computer'."
  cat /tmp/iproxy_webcam.log
  exit 1
fi

echo "Membuka stream H.264 dari iPhone (tekan 'q' atau Ctrl+C untuk berhenti)..."
ffplay \
  -fflags nobuffer \
  -flags low_delay \
  -framedrop \
  -probesize 32 \
  -analyzeduration 0 \
  -f h264 \
  -i "tcp://127.0.0.1:${LOCAL_PORT}"
