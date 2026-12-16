import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Network
import VideoToolbox

// MARK: - Configuration Types

enum CameraLens: Int, CaseIterable {
    case wide = 0
    case telephoto = 1
    case front = 2

    var title: String {
        switch self {
        case .wide: return "Wide 1x"
        case .telephoto: return "Tele 2x"
        case .front: return "Front"
        }
    }

    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .wide, .front: return .builtInWideAngleCamera
        case .telephoto: return .builtInTelephotoCamera
        }
    }

    var position: AVCaptureDevice.Position {
        switch self {
        case .wide, .telephoto: return .back
        case .front: return .front
        }
    }
}

enum StreamResolution: Int, CaseIterable {
    case hd1080p60 = 0
    case uhd4k30 = 1

    var title: String {
        switch self {
        case .hd1080p60: return "1080p 60"
        case .uhd4k30: return "4K 30"
        }
    }

    var width: Int32 {
        switch self {
        case .hd1080p60: return 1920
        case .uhd4k30: return 3840
        }
    }

    var height: Int32 {
        switch self {
        case .hd1080p60: return 1080
        case .uhd4k30: return 2160
        }
    }

    var fps: Int32 {
        switch self {
        case .hd1080p60: return 60
        case .uhd4k30: return 30
        }
    }

    var bitrate: Int {
        switch self {
        case .hd1080p60: return 12_000_000 // 12 Mbps
        case .uhd4k30: return 25_000_000   // 25 Mbps
        }
    }
}

enum StreamState {
    case stopped
    case listening(port: UInt16)
    case streaming(clientCount: Int, actualFPS: Int32, resolutionLabel: String)
    case error(String)
}

protocol CameraStreamerDelegate: AnyObject {
    func cameraStreamer(_ streamer: CameraStreamer, didUpdateState state: StreamState)
    func cameraStreamer(_ streamer: CameraStreamer, didUpdateFocusSupport isSupported: Bool, lensPosition: Float)
    func cameraStreamer(_ streamer: CameraStreamer, didEncounterWarning message: String)
}

// MARK: - Client Wrapper

private final class ClientConnection {
    let id = UUID()
    let connection: NWConnection
    var pendingWrites = 0
    var needsKeyframe = true

    init(connection: NWConnection) {
        self.connection = connection
    }
}

// MARK: - CameraStreamer

final class CameraStreamer: NSObject {

    weak var delegate: CameraStreamerDelegate?

    let captureSession = AVCaptureSession()
    let listenPort: UInt16

    private(set) var currentLens: CameraLens = .wide
    private(set) var currentResolution: StreamResolution = .hd1080p60
    private(set) var currentOrientation: AVCaptureVideoOrientation = .landscapeRight

    private let sessionQueue = DispatchQueue(label: "com.camostudio.camera.session", qos: .userInteractive)
    private let networkQueue = DispatchQueue(label: "com.camostudio.camera.network", qos: .userInteractive)

    private var currentDevice: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private let videoOutput = AVCaptureVideoDataOutput()

    private var compressionSession: VTCompressionSession?
    private var encoderWidth: Int32 = 0
    private var encoderHeight: Int32 = 0
    private var encoderBitrate: Int = 0
    private var actualConfiguredFPS: Int32 = 60
    private var forceNextKeyframe = false

    private var listener: NWListener?
    private var clients: [UUID: ClientConnection] = [:]

    private static let annexBStartCode = Data([0x00, 0x00, 0x00, 0x01])

    init(port: UInt16 = 8888) {
        self.listenPort = port
        super.init()
    }

    deinit {
        stop()
    }

    // MARK: - Lifecycle

    func start() {
        sessionQueue.async { [weak self] in
            self?.setupCaptureSession()
            self?.startNetworkListener()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.captureSession.isRunning {
                self.captureSession.stopRunning()
            }
            self.teardownEncoder()
        }
        networkQueue.async { [weak self] in
            guard let self = self else { return }
            self.listener?.cancel()
            self.listener = nil
            for client in self.clients.values {
                client.connection.cancel()
            }
            self.clients.removeAll()
            self.notifyState(.stopped)
        }
    }

    // MARK: - Camera & Resolution Controls

    func setLens(_ lens: CameraLens) {
        sessionQueue.async { [weak self] in
            guard let self = self, lens != self.currentLens else { return }
            self.currentLens = lens
            self.reconfigureCameraInputAndFormat()
        }
    }

    func setResolution(_ resolution: StreamResolution) {
        sessionQueue.async { [weak self] in
            guard let self = self, resolution != self.currentResolution else { return }
            self.currentResolution = resolution
            self.reconfigureFormatOnCurrentDevice()
        }
    }

    func setVideoOrientation(_ orientation: AVCaptureVideoOrientation) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.currentOrientation = orientation
            if let connection = self.videoOutput.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
        }
    }

    // MARK: - Manual Focus Controls

    func setAutoFocus() {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                } else if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengaktifkan Auto Focus: \(error.localizedDescription)")
            }
        }
    }

    func setManualFocus(lensPosition: Float) {
        let clamped = max(0.0, min(1.0, lensPosition))
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            guard device.isLockingFocusWithCustomLensPositionSupported else { return }
            do {
                try device.lockForConfiguration()
                device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengatur Manual Focus: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Exposure (ISO) & White Balance Controls

    func setAutoExposure() {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengaktifkan Auto Exposure: \(error.localizedDescription)")
            }
        }
    }

    func setManualExposure(normalizedISO: Float) {
        let clamped = max(0.0, min(1.0, normalizedISO))
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            guard device.isExposureModeSupported(.custom) else { return }
            let minISO = device.activeFormat.minISO
            let maxISO = device.activeFormat.maxISO
            let targetISO = minISO + (maxISO - minISO) * clamped
            do {
                try device.lockForConfiguration()
                device.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration, iso: targetISO, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengatur Manual ISO: \(error.localizedDescription)")
            }
        }
    }

    func setAutoWhiteBalance() {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengaktifkan Auto WB: \(error.localizedDescription)")
            }
        }
    }

    func setManualWhiteBalance(normalizedTemp: Float) {
        let clamped = max(0.0, min(1.0, normalizedTemp))
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            guard device.isWhiteBalanceModeSupported(.locked) else { return }
            let temperature: Float = 3000.0 + (7500.0 - 3000.0) * clamped
            let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: temperature, tint: 0)
            var gains = device.deviceWhiteBalanceGains(for: tempAndTint)
            let maxGain = device.maxWhiteBalanceGain
            gains.redGain = max(1.0, min(maxGain, gains.redGain))
            gains.greenGain = max(1.0, min(maxGain, gains.greenGain))
            gains.blueGain = max(1.0, min(maxGain, gains.blueGain))
            do {
                try device.lockForConfiguration()
                device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                self?.notifyWarning("Gagal mengatur Manual WB: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - AVFoundation Setup

    private func setupCaptureSession() {
        captureSession.beginConfiguration()
        captureSession.sessionPreset = .inputPriority

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)

        if captureSession.canAddOutput(videoOutput) {
            captureSession.addOutput(videoOutput)
        }

        captureSession.commitConfiguration()
        reconfigureCameraInputAndFormat()

        if !captureSession.isRunning {
            captureSession.startRunning()
        }
    }

    private func discoverDevice(for lens: CameraLens) -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [lens.deviceType],
            mediaType: .video,
            position: lens.position
        )
        return discovery.devices.first
    }

    private func reconfigureCameraInputAndFormat() {
        guard let device = discoverDevice(for: currentLens) else {
            notifyWarning("Kamera \(currentLens.title) tidak tersedia di perangkat ini.")
            return
        }

        captureSession.beginConfiguration()
        if let existingInput = currentInput {
            captureSession.removeInput(existingInput)
            currentInput = nil
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if captureSession.canAddInput(input) {
                captureSession.addInput(input)
                currentInput = input
                currentDevice = device
            } else {
                captureSession.commitConfiguration()
                notifyState(.error("Tidak dapat menambahkan input kamera."))
                return
            }
        } catch {
            captureSession.commitConfiguration()
            notifyState(.error("Error kamera: \(error.localizedDescription)"))
            return
        }

        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = currentOrientation
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = (currentLens == .front)
            }
        }

        captureSession.commitConfiguration()
        reconfigureFormatOnCurrentDevice()

        let supportsManualFocus = device.isLockingFocusWithCustomLensPositionSupported
        let lensPos = device.lensPosition
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.cameraStreamer(self, didUpdateFocusSupport: supportsManualFocus, lensPosition: lensPos)
        }
    }

    private func reconfigureFormatOnCurrentDevice() {
        guard let device = currentDevice else { return }

        let targetW = currentResolution.width
        let targetH = currentResolution.height
        let targetFPS = currentResolution.fps

        guard let selection = selectBestFormat(for: device, targetWidth: targetW, targetHeight: targetH, targetFPS: targetFPS) else {
            notifyWarning("Format video tidak ditemukan untuk \(currentResolution.title).")
            return
        }

        do {
            try device.lockForConfiguration()
            device.activeFormat = selection.format
            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(selection.fps))
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
            device.unlockForConfiguration()

            actualConfiguredFPS = selection.fps
            teardownEncoder()
            forceNextKeyframe = true

            if selection.fps != targetFPS || selection.dimensions.width != targetW {
                notifyWarning("\(currentLens.title) menyesuaikan ke \(selection.dimensions.width)x\(selection.dimensions.height) @ \(selection.fps)fps")
            }

            refreshStreamState()
        } catch {
            notifyWarning("Gagal mengunci konfigurasi format: \(error.localizedDescription)")
        }
    }

    private struct FormatSelection {
        let format: AVCaptureDevice.Format
        let fps: Int32
        let dimensions: CMVideoDimensions
    }

    private func selectBestFormat(
        for device: AVCaptureDevice,
        targetWidth: Int32,
        targetHeight: Int32,
        targetFPS: Int32
    ) -> FormatSelection? {
        var exactMatch: FormatSelection?
        var fallbackSameRes: FormatSelection?
        var fallbackBest: FormatSelection?

        for format in device.formats {
            let subType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            guard subType == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                  subType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else {
                continue
            }

            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let maxSupportedFPS = format.videoSupportedFrameRateRanges
                .map { Int32($0.maxFrameRate.rounded(.down)) }
                .max() ?? 30

            let supportsTargetFPS = format.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= Double(targetFPS) && Double(targetFPS) <= $0.maxFrameRate
            }

            if dims.width == targetWidth && dims.height == targetHeight {
                if supportsTargetFPS {
                    exactMatch = FormatSelection(format: format, fps: targetFPS, dimensions: dims)
                    break
                } else if fallbackSameRes == nil || maxSupportedFPS > fallbackSameRes!.fps {
                    fallbackSameRes = FormatSelection(format: format, fps: min(targetFPS, maxSupportedFPS), dimensions: dims)
                }
            } else if dims.width <= targetWidth && dims.height <= targetHeight {
                let candidateFPS = min(targetFPS, maxSupportedFPS)
                if let currentBest = fallbackBest {
                    if dims.width > currentBest.dimensions.width ||
                        (dims.width == currentBest.dimensions.width && candidateFPS > currentBest.fps) {
                        fallbackBest = FormatSelection(format: format, fps: candidateFPS, dimensions: dims)
                    }
                } else {
                    fallbackBest = FormatSelection(format: format, fps: candidateFPS, dimensions: dims)
                }
            }
        }

        return exactMatch ?? fallbackSameRes ?? fallbackBest
    }

    // MARK: - VideoToolbox Encoder

    private func setupEncoderIfNeeded(width: Int32, height: Int32) {
        let targetBitrate = currentResolution.bitrate
        if let _ = compressionSession,
           encoderWidth == width,
           encoderHeight == height,
           encoderBitrate == targetBitrate {
            return
        }

        teardownEncoder()

        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: compressionOutputCallback,
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &session
        )

        guard status == noErr, let createdSession = session else {
            notifyState(.error("Gagal membuat VTCompressionSession (code: \(status))"))
            return
        }

        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_H264EntropyMode, value: kVTH264EntropyMode_CABAC)
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: targetBitrate))
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: actualConfiguredFPS))
        VTSessionSetProperty(createdSession, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: actualConfiguredFPS))

        VTCompressionSessionPrepareToEncodeFrames(createdSession)

        self.compressionSession = createdSession
        self.encoderWidth = width
        self.encoderHeight = height
        self.encoderBitrate = targetBitrate
    }

    private func teardownEncoder() {
        if let session = compressionSession {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
            compressionSession = nil
        }
        encoderWidth = 0
        encoderHeight = 0
    }

    private let compressionOutputCallback: VTCompressionOutputCallback = { outputCallbackRefCon, _, status, _, sampleBuffer in
        guard status == noErr,
              let refCon = outputCallbackRefCon,
              let sampleBuffer = sampleBuffer else {
            return
        }
        let streamer = Unmanaged<CameraStreamer>.fromOpaque(refCon).takeUnretainedValue()
        streamer.handleEncodedSampleBuffer(sampleBuffer)
    }

    private func handleEncodedSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        var isKeyframe = false
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first {
            let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
            isKeyframe = !notSync
        } else {
            isKeyframe = true
        }

        var annexBData = Data()

        // Prepend SPS & PPS on every keyframe so any newly attached decoder can sync immediately
        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var spsPointer: UnsafePointer<UInt8>?
            var spsSize: Int = 0
            var spsCount: Int = 0
            let spsStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                formatDesc,
                parameterSetIndex: 0,
                parameterSetPointerOut: &spsPointer,
                parameterSetSizeOut: &spsSize,
                parameterSetCountOut: &spsCount,
                nalUnitHeaderLengthOut: nil
            )

            var ppsPointer: UnsafePointer<UInt8>?
            var ppsSize: Int = 0
            let ppsStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                formatDesc,
                parameterSetIndex: 1,
                parameterSetPointerOut: &ppsPointer,
                parameterSetSizeOut: &ppsSize,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )

            if spsStatus == noErr, let sps = spsPointer,
               ppsStatus == noErr, let pps = ppsPointer {
                annexBData.append(Self.annexBStartCode)
                annexBData.append(sps, count: spsSize)
                annexBData.append(Self.annexBStartCode)
                annexBData.append(pps, count: ppsSize)
            }
        }

        // Convert AVCC 4-byte length-prefixed NALUs to Annex-B start codes
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength: Int = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let blockStatus = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )

        guard blockStatus == kCMBlockBufferNoErr, let basePtr = dataPointer else { return }

        var offset = 0
        let avccHeaderLength = 4
        while offset + avccHeaderLength <= totalLength {
            var nalUnitLength: UInt32 = 0
            memcpy(&nalUnitLength, basePtr.advanced(by: offset), avccHeaderLength)
            nalUnitLength = CFSwapInt32BigToHost(nalUnitLength)
            offset += avccHeaderLength

            let naluLenInt = Int(nalUnitLength)
            guard naluLenInt > 0, offset + naluLenInt <= totalLength else { break }

            annexBData.append(Self.annexBStartCode)
            annexBData.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(basePtr.advanced(by: offset)).assumingMemoryBound(to: UInt8.self),
                count: naluLenInt
            ))
            offset += naluLenInt
        }

        if !annexBData.isEmpty {
            broadcast(data: annexBData, isKeyframe: isKeyframe)
        }
    }

    // MARK: - NWListener (USB TCP Server)

    private func startNetworkListener() {
        networkQueue.async { [weak self] in
            guard let self = self else { return }
            self.listener?.cancel()

            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true

            let parameters = NWParameters(tls: nil, tcp: tcpOptions)
            parameters.allowLocalEndpointReuse = true

            guard let port = NWEndpoint.Port(rawValue: self.listenPort) else {
                self.notifyState(.error("Port tidak valid: \(self.listenPort)"))
                return
            }

            do {
                let newListener = try NWListener(using: parameters, on: port)
                newListener.stateUpdateHandler = { [weak self] state in
                    guard let self = self else { return }
                    switch state {
                    case .ready:
                        self.refreshStreamState()
                    case .failed(let error):
                        self.notifyState(.error("Listener gagal: \(error.localizedDescription)"))
                    case .cancelled:
                        self.notifyState(.stopped)
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleNewConnection(connection)
                }

                newListener.start(queue: self.networkQueue)
                self.listener = newListener
            } catch {
                self.notifyState(.error("Gagal membuat NWListener: \(error.localizedDescription)"))
            }
        }
    }

    private func handleNewConnection(_ nwConnection: NWConnection) {
        let client = ClientConnection(connection: nwConnection)

        nwConnection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.clients[client.id] = client
                self.sessionQueue.async {
                    self.forceNextKeyframe = true
                }
                self.refreshStreamState()
            case .failed, .cancelled:
                self.clients.removeValue(forKey: client.id)
                nwConnection.cancel()
                self.refreshStreamState()
            default:
                break
            }
        }

        nwConnection.start(queue: networkQueue)
    }

    private func broadcast(data: Data, isKeyframe: Bool) {
        networkQueue.async { [weak self] in
            guard let self = self, !self.clients.isEmpty else { return }

            for client in self.clients.values {
                if client.needsKeyframe && !isKeyframe {
                    continue
                }
                if isKeyframe {
                    client.needsKeyframe = false
                }

                // Drop non-keyframes when USB buffer backs up to keep latency near zero
                if client.pendingWrites > 4 && !isKeyframe {
                    continue
                }

                client.pendingWrites += 1
                client.connection.send(content: data, completion: .contentProcessed { [weak self, weak client] error in
                    guard let self = self, let client = client else { return }
                    client.pendingWrites = max(0, client.pendingWrites - 1)
                    if error != nil {
                        self.clients.removeValue(forKey: client.id)
                        client.connection.cancel()
                        self.refreshStreamState()
                    }
                })
            }
        }
    }

    // MARK: - State Notifications

    private func refreshStreamState() {
        networkQueue.async { [weak self] in
            guard let self = self else { return }
            let count = self.clients.count
            if count > 0 {
                let resLabel = "\(self.encoderWidth > 0 ? self.encoderWidth : self.currentResolution.width)x\(self.encoderHeight > 0 ? self.encoderHeight : self.currentResolution.height)"
                self.notifyState(.streaming(clientCount: count, actualFPS: self.actualConfiguredFPS, resolutionLabel: resLabel))
            } else if self.listener?.state == .ready {
                self.notifyState(.listening(port: self.listenPort))
            }
        }
    }

    private func notifyState(_ state: StreamState) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.cameraStreamer(self, didUpdateState: state)
        }
    }

    private func notifyWarning(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.cameraStreamer(self, didEncounterWarning: message)
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraStreamer: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let width = Int32(CVPixelBufferGetWidth(imageBuffer))
        let height = Int32(CVPixelBufferGetHeight(imageBuffer))
        setupEncoderIfNeeded(width: width, height: height)

        guard let session = compressionSession else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)

        var frameProperties: CFDictionary?
        if forceNextKeyframe {
            forceNextKeyframe = false
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }

        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: imageBuffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: frameProperties,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
    }
}
