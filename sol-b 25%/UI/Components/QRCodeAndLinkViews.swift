// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 4 QR Code display (CoreImage CIQRCodeGenerator, iOS 15+) and guarded Camera QR Scanner
// (AVCaptureSession + AVCaptureMetadataOutput, gated on NSCameraUsageDescription in Info.plist).

import AVFoundation
import CoreImage
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum QRScannerCapabilities {
    /// True only when Info.plist declares `NSCameraUsageDescription` and a video camera exists.
    /// Prevents TCC crashes on iOS if the build target has not added the camera usage string yet.
    static var isCameraScannerAvailable: Bool {
        #if canImport(UIKit) && !targetEnvironment(simulator)
        guard let desc = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String,
              !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return AVCaptureDevice.default(for: .video) != nil
        #else
        return false
        #endif
    }
}

#if canImport(UIKit)
struct URLShareActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

enum QRCodeImageRenderer {
    private static let context = CIContext()

    static func makeImage(for text: String, scale: CGFloat = 10) -> UIImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
#endif

@MainActor
struct QRCodeShareSheetView: View {
    let title: String
    let subtitle: String
    let shareURL: URL

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var copied: Bool = false
    @State private var isSharePresented: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: tokens.spacingLarge) {
                        VStack(spacing: 6) {
                            Text(title)
                                .font(.title3.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                                .multilineTextAlignment(.center)
                            if !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.subheadline)
                                    .foregroundColor(tokens.secondaryText)
                                    .multilineTextAlignment(.center)
                            }
                        }

                        #if canImport(UIKit)
                        if let qrImage = QRCodeImageRenderer.makeImage(for: shareURL.absoluteString) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 220, height: 220)
                                .padding(16)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.white)
                                )
                                .accessibilityLabel("QR code for \(title)")
                        }
                        #endif

                        Text(shareURL.absoluteString)
                            .font(.caption.monospaced())
                            .foregroundColor(tokens.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, tokens.spacingMedium)

                        HStack(spacing: tokens.spacingMedium) {
                            Button {
                                #if canImport(UIKit)
                                UIPasteboard.general.string = shareURL.absoluteString
                                copied = true
                                #endif
                            } label: {
                                Label(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(tokens.primaryText)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(
                                        Capsule().fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                                    )
                            }
                            .buttonStyle(.plain)

                            Button {
                                isSharePresented = true
                            } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(tokens.onAccent)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Capsule().fill(tokens.accent))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(tokens.spacingLarge)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Share & QR")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $isSharePresented) {
                #if canImport(UIKit)
                URLShareActivitySheet(url: shareURL)
                #endif
            }
        }
        .navigationViewStyle(.stack)
    }
}

@MainActor
struct QRScannerSheetView: View {
    let title: String
    let onScan: @MainActor (String) -> Void

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss

    @State private var scannerError: String?

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                #if canImport(UIKit)
                if QRScannerCapabilities.isCameraScannerAvailable {
                    QRCodeCameraPreview(
                        onCodeScanned: { code in
                            onScan(code)
                            dismiss()
                        },
                        onFailure: { message in
                            scannerError = message
                        }
                    )
                    .ignoresSafeArea()
                } else {
                    Text("Camera QR scanning is unavailable on this device.")
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .padding()
                }
                #endif

                if let scannerError {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.fill")
                            .font(.largeTitle)
                            .foregroundColor(.white)
                        Text(scannerError)
                            .font(.subheadline)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.75)))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

#if canImport(UIKit)
private struct QRCodeCameraPreview: UIViewControllerRepresentable {
    let onCodeScanned: @MainActor (String) -> Void
    let onFailure: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> QRCodeScannerViewController {
        QRCodeScannerViewController(onCodeScanned: onCodeScanned, onFailure: onFailure)
    }

    func updateUIViewController(_ uiViewController: QRCodeScannerViewController, context: Context) {}
}

private final class QRCodeScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let onCodeScanned: @MainActor (String) -> Void
    private let onFailure: @MainActor (String) -> Void
    private var didEmitCode = false

    init(
        onCodeScanned: @escaping @MainActor (String) -> Void,
        onFailure: @escaping @MainActor (String) -> Void
    ) {
        self.onCodeScanned = onCodeScanned
        self.onFailure = onFailure
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        checkPermissionAndConfigure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [session] in
                session.stopRunning()
            }
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.configureSession()
                    } else {
                        self.onFailure("Camera permission is required to scan QR codes.")
                    }
                }
            }
        default:
            Task { @MainActor in
                onFailure("Camera access is disabled. Enable it in Settings to scan QR codes.")
            }
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            Task { @MainActor in
                onFailure("Could not access the camera for QR scanning.")
            }
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            Task { @MainActor in
                onFailure("QR code detection is unavailable on this device.")
            }
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview

        DispatchQueue.global(qos: .userInitiated).async { [session] in
            session.startRunning()
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmitCode,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }
        didEmitCode = true
        DispatchQueue.global(qos: .userInitiated).async { [session] in
            session.stopRunning()
        }
        Task { @MainActor in
            onCodeScanned(value)
        }
    }
}
#endif
