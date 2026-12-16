import AVFoundation
import UIKit

final class CameraViewController: UIViewController {

    private enum ManualControlTab: Int {
        case focus = 0
        case iso = 1
        case whiteBalance = 2
    }

    private let streamer = CameraStreamer(port: 8888)
    private var previewLayer: AVCaptureVideoPreviewLayer!

    // MARK: - UI Elements

    private let statusContainer: UIVisualEffectView = {
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        let view = UIVisualEffectView(effect: blur)
        view.layer.cornerRadius = 16
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let statusDot: UIView = {
        let view = UIView()
        view.backgroundColor = .systemYellow
        view.layer.cornerRadius = 5
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let statusLabel: UILabel = {
        let label = UILabel()
        label.text = "Menyiapkan kamera..."
        label.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let dimButton: UIButton = {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        button.setImage(UIImage(systemName: "moon.fill", withConfiguration: config), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        button.layer.cornerRadius = 18
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let hudToggleButton: UIButton = {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        button.setImage(UIImage(systemName: "eye.slash.fill", withConfiguration: config), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        button.layer.cornerRadius = 18
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let controlsContainer: UIVisualEffectView = {
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        let view = UIVisualEffectView(effect: blur)
        view.layer.cornerRadius = 18
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let lensSegmentedControl: UISegmentedControl = {
        let items = CameraLens.allCases.map { $0.title }
        let control = UISegmentedControl(items: items)
        control.selectedSegmentIndex = CameraLens.wide.rawValue
        control.translatesAutoresizingMaskIntoConstraints = false
        return control
    }()

    private let resolutionSegmentedControl: UISegmentedControl = {
        let items = StreamResolution.allCases.map { $0.title }
        let control = UISegmentedControl(items: items)
        control.selectedSegmentIndex = StreamResolution.hd1080p60.rawValue
        control.translatesAutoresizingMaskIntoConstraints = false
        return control
    }()

    private let controlTabSegmentedControl: UISegmentedControl = {
        let control = UISegmentedControl(items: ["Focus", "ISO", "WB"])
        control.selectedSegmentIndex = 0
        control.translatesAutoresizingMaskIntoConstraints = false
        return control
    }()

    private let manualModeButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle("AUTO", for: .normal)
        button.titleLabel?.font = .monospacedSystemFont(ofSize: 12, weight: .bold)
        button.tintColor = .white
        button.backgroundColor = .systemBlue
        button.layer.cornerRadius = 8
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let manualSlider: UISlider = {
        let slider = UISlider()
        slider.minimumValue = 0.0
        slider.maximumValue = 1.0
        slider.value = 0.5
        slider.isEnabled = false
        slider.translatesAutoresizingMaskIntoConstraints = false
        return slider
    }()

    private let manualValueLabel: UILabel = {
        let label = UILabel()
        label.text = "AUTO"
        label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .lightGray
        label.textAlignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private var activeTab: ManualControlTab = .focus
    private var isManualFocus = false
    private var isManualISO = false
    private var isManualWB = false
    private var focusValue: Float = 0.5
    private var isoValue: Float = 0.35
    private var wbValue: Float = 0.5
    private var isFocusSupported = true
    private var isHUDHidden = false
    private var isScreenDimmed = false
    private var originalBrightness: CGFloat = UIScreen.main.brightness

    // MARK: - Lifecycle

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        streamer.delegate = self
        setupPreviewLayer()
        setupUI()
        checkCameraPermissionAndStart()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
        syncVideoOrientation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.previewLayer.frame = CGRect(origin: .zero, size: size)
            self.syncVideoOrientation()
        })
    }

    // MARK: - Setup

    private func setupPreviewLayer() {
        previewLayer = AVCaptureVideoPreviewLayer(session: streamer.captureSession)
        previewLayer.videoGravity = .resizeAspect
        previewLayer.frame = view.bounds
        view.layer.addSublayer(previewLayer)
    }

    private func setupUI() {
        // Top status pill & utility buttons
        view.addSubview(statusContainer)
        statusContainer.contentView.addSubview(statusDot)
        statusContainer.contentView.addSubview(statusLabel)
        view.addSubview(dimButton)
        view.addSubview(hudToggleButton)

        // Bottom controls panel
        view.addSubview(controlsContainer)

        let manualRow = UIStackView(arrangedSubviews: [manualModeButton, manualSlider, manualValueLabel])
        manualRow.axis = .horizontal
        manualRow.spacing = 10
        manualRow.alignment = .center
        manualRow.translatesAutoresizingMaskIntoConstraints = false

        let topControlsRow = UIStackView(arrangedSubviews: [lensSegmentedControl, resolutionSegmentedControl])
        topControlsRow.axis = .horizontal
        topControlsRow.spacing = 10
        topControlsRow.distribution = .fillEqually
        topControlsRow.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = UIStackView(arrangedSubviews: [topControlsRow, controlTabSegmentedControl, manualRow])
        mainStack.axis = .vertical
        mainStack.spacing = 10
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        controlsContainer.contentView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            statusContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            statusContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            statusContainer.heightAnchor.constraint(equalToConstant: 32),

            statusDot.leadingAnchor.constraint(equalTo: statusContainer.contentView.leadingAnchor, constant: 12),
            statusDot.centerYAnchor.constraint(equalTo: statusContainer.contentView.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 10),
            statusDot.heightAnchor.constraint(equalToConstant: 10),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: statusContainer.contentView.trailingAnchor, constant: -14),
            statusLabel.centerYAnchor.constraint(equalTo: statusContainer.contentView.centerYAnchor),

            hudToggleButton.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            hudToggleButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            hudToggleButton.widthAnchor.constraint(equalToConstant: 36),
            hudToggleButton.heightAnchor.constraint(equalToConstant: 36),

            dimButton.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            dimButton.trailingAnchor.constraint(equalTo: hudToggleButton.leadingAnchor, constant: -10),
            dimButton.widthAnchor.constraint(equalToConstant: 36),
            dimButton.heightAnchor.constraint(equalToConstant: 36),

            controlsContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            controlsContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            controlsContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            controlsContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            controlsContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 560),

            mainStack.topAnchor.constraint(equalTo: controlsContainer.contentView.topAnchor, constant: 12),
            mainStack.bottomAnchor.constraint(equalTo: controlsContainer.contentView.bottomAnchor, constant: -12),
            mainStack.leadingAnchor.constraint(equalTo: controlsContainer.contentView.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: controlsContainer.contentView.trailingAnchor, constant: -14),

            manualModeButton.widthAnchor.constraint(equalToConstant: 52),
            manualModeButton.heightAnchor.constraint(equalToConstant: 30),
            manualValueLabel.widthAnchor.constraint(equalToConstant: 52)
        ])

        lensSegmentedControl.addTarget(self, action: #selector(lensChanged), for: .valueChanged)
        resolutionSegmentedControl.addTarget(self, action: #selector(resolutionChanged), for: .valueChanged)
        controlTabSegmentedControl.addTarget(self, action: #selector(controlTabChanged), for: .valueChanged)
        manualModeButton.addTarget(self, action: #selector(manualModeTapped), for: .touchUpInside)
        manualSlider.addTarget(self, action: #selector(manualSliderChanged), for: .valueChanged)
        dimButton.addTarget(self, action: #selector(toggleDimScreen), for: .touchUpInside)
        hudToggleButton.addTarget(self, action: #selector(toggleHUD), for: .touchUpInside)
    }

    private func checkCameraPermissionAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            streamer.start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.streamer.start()
                    } else {
                        self?.showPermissionAlert()
                    }
                }
            }
        default:
            showPermissionAlert()
        }
    }

    private func showPermissionAlert() {
        statusDot.backgroundColor = .systemRed
        statusLabel.text = "Izin kamera ditolak"
        let alert = UIAlertController(
            title: "Akses Kamera Diperlukan",
            message: "Buka Pengaturan > Privasi > Kamera untuk mengizinkan aplikasi ini menggunakan kamera.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Buka Pengaturan", style: .default) { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        })
        alert.addAction(UIAlertAction(title: "Tutup", style: .cancel))
        present(alert, animated: true)
    }

    private func syncVideoOrientation() {
        guard let interfaceOrientation = view.window?.windowScene?.interfaceOrientation else { return }
        let videoOrientation: AVCaptureVideoOrientation
        switch interfaceOrientation {
        case .landscapeLeft: videoOrientation = .landscapeLeft
        case .landscapeRight: videoOrientation = .landscapeRight
        case .portraitUpsideDown: videoOrientation = .portraitUpsideDown
        default: videoOrientation = .portrait
        }

        if let connection = previewLayer.connection, connection.isVideoOrientationSupported {
            connection.videoOrientation = videoOrientation
        }
        streamer.setVideoOrientation(videoOrientation)
    }

    // MARK: - Actions

    @objc private func lensChanged() {
        guard let lens = CameraLens(rawValue: lensSegmentedControl.selectedSegmentIndex) else { return }
        streamer.setLens(lens)
    }

    @objc private func resolutionChanged() {
        guard let res = StreamResolution(rawValue: resolutionSegmentedControl.selectedSegmentIndex) else { return }
        streamer.setResolution(res)
    }

    @objc private func controlTabChanged() {
        activeTab = ManualControlTab(rawValue: controlTabSegmentedControl.selectedSegmentIndex) ?? .focus
        updateManualControlUI()
    }

    @objc private func manualModeTapped() {
        switch activeTab {
        case .focus:
            guard isFocusSupported else { return }
            isManualFocus.toggle()
            if isManualFocus {
                streamer.setManualFocus(lensPosition: focusValue)
            } else {
                streamer.setAutoFocus()
            }
        case .iso:
            isManualISO.toggle()
            if isManualISO {
                streamer.setManualExposure(normalizedISO: isoValue)
            } else {
                streamer.setAutoExposure()
            }
        case .whiteBalance:
            isManualWB.toggle()
            if isManualWB {
                streamer.setManualWhiteBalance(normalizedTemp: wbValue)
            } else {
                streamer.setAutoWhiteBalance()
            }
        }
        updateManualControlUI()
    }

    @objc private func manualSliderChanged() {
        let value = manualSlider.value
        switch activeTab {
        case .focus:
            guard isManualFocus, isFocusSupported else { return }
            focusValue = value
            manualValueLabel.text = String(format: "%.2f", value)
            streamer.setManualFocus(lensPosition: value)
        case .iso:
            guard isManualISO else { return }
            isoValue = value
            manualValueLabel.text = String(format: "%.0f%%", value * 100)
            streamer.setManualExposure(normalizedISO: value)
        case .whiteBalance:
            guard isManualWB else { return }
            wbValue = value
            let kelvin = Int(3000 + 4500 * value)
            manualValueLabel.text = "\(kelvin)K"
            streamer.setManualWhiteBalance(normalizedTemp: value)
        }
    }

    @objc private func toggleDimScreen() {
        isScreenDimmed.toggle()
        if isScreenDimmed {
            originalBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.05
            dimButton.tintColor = .systemYellow
        } else {
            UIScreen.main.brightness = originalBrightness
            dimButton.tintColor = .white
        }
    }

    @objc private func toggleHUD() {
        isHUDHidden.toggle()
        UIView.animate(withDuration: 0.2) {
            self.controlsContainer.alpha = self.isHUDHidden ? 0.0 : 1.0
            self.statusContainer.alpha = self.isHUDHidden ? 0.35 : 1.0
        }
        let iconName = isHUDHidden ? "eye.fill" : "eye.slash.fill"
        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        hudToggleButton.setImage(UIImage(systemName: iconName, withConfiguration: config), for: .normal)
    }

    private func updateManualControlUI() {
        switch activeTab {
        case .focus:
            if !isFocusSupported {
                manualModeButton.setTitle("FIXED", for: .normal)
                manualModeButton.backgroundColor = .darkGray
                manualModeButton.isEnabled = false
                manualSlider.isEnabled = false
                manualValueLabel.text = "N/A"
                return
            }
            manualModeButton.isEnabled = true
            manualSlider.value = focusValue
            if isManualFocus {
                manualModeButton.setTitle("MF", for: .normal)
                manualModeButton.backgroundColor = .systemOrange
                manualSlider.isEnabled = true
                manualValueLabel.text = String(format: "%.2f", focusValue)
            } else {
                manualModeButton.setTitle("AF", for: .normal)
                manualModeButton.backgroundColor = .systemBlue
                manualSlider.isEnabled = false
                manualValueLabel.text = "AUTO"
            }
        case .iso:
            manualModeButton.isEnabled = true
            manualSlider.value = isoValue
            if isManualISO {
                manualModeButton.setTitle("MAN", for: .normal)
                manualModeButton.backgroundColor = .systemOrange
                manualSlider.isEnabled = true
                manualValueLabel.text = String(format: "%.0f%%", isoValue * 100)
            } else {
                manualModeButton.setTitle("AUTO", for: .normal)
                manualModeButton.backgroundColor = .systemBlue
                manualSlider.isEnabled = false
                manualValueLabel.text = "AUTO"
            }
        case .whiteBalance:
            manualModeButton.isEnabled = true
            manualSlider.value = wbValue
            if isManualWB {
                manualModeButton.setTitle("MAN", for: .normal)
                manualModeButton.backgroundColor = .systemOrange
                manualSlider.isEnabled = true
                let kelvin = Int(3000 + 4500 * wbValue)
                manualValueLabel.text = "\(kelvin)K"
            } else {
                manualModeButton.setTitle("AUTO", for: .normal)
                manualModeButton.backgroundColor = .systemBlue
                manualSlider.isEnabled = false
                manualValueLabel.text = "AUTO"
            }
        }
    }
}

// MARK: - CameraStreamerDelegate

extension CameraViewController: CameraStreamerDelegate {
    func cameraStreamer(_ streamer: CameraStreamer, didUpdateState state: StreamState) {
        switch state {
        case .stopped:
            statusDot.backgroundColor = .systemGray
            statusLabel.text = "Berhenti"
        case .listening(let port):
            statusDot.backgroundColor = .systemYellow
            statusLabel.text = "USB Listening :\(port)"
        case .streaming(let clientCount, let actualFPS, let resolutionLabel):
            statusDot.backgroundColor = .systemGreen
            statusLabel.text = "LIVE (\(clientCount)) • \(resolutionLabel) @ \(actualFPS)fps"
        case .error(let message):
            statusDot.backgroundColor = .systemRed
            statusLabel.text = message
        }
    }

    func cameraStreamer(_ streamer: CameraStreamer, didUpdateFocusSupport isSupported: Bool, lensPosition: Float) {
        isFocusSupported = isSupported
        isManualFocus = false
        isManualISO = false
        isManualWB = false
        focusValue = lensPosition
        updateManualControlUI()
    }

    func cameraStreamer(_ streamer: CameraStreamer, didEncounterWarning message: String) {
        statusLabel.text = message
    }
}
