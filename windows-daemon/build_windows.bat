@echo off
setlocal
echo Building iphonecam.exe for Windows (amd64)...
set GOOS=windows
set GOARCH=amd64
go build -ldflags="-s -w" -o iphonecam.exe .
if %errorlevel% neq 0 (
    echo Build gagal!
    exit /b %errorlevel%
)
echo Build sukses: iphonecam.exe
endlocal
