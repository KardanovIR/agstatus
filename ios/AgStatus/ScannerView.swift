import SwiftUI
import UIKit
import AVFoundation
import Vision
import VisionKit

/// Full-screen QR scanner for the setup code printed by the pairing command.
/// Falls back to a paste field when live scanning isn't available.
struct ScannerView: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// nil while we're still checking camera support/permission.
    @State private var scanningAvailable: Bool?
    @State private var hint: String?
    @State private var pending: Board?
    @State private var enteringLink = false

    var body: some View {
        NavigationStack {
            Group {
                switch scanningAvailable {
                case .none:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .some(true) where !enteringLink:
                    scannerBody
                case .some:
                    BoardLinkForm(cameraUnavailable: scanningAvailable == false)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(enteringLink || scanningAvailable == false ? "Paste board link" : "Scan setup QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        pending = nil
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close scanner")
                }
            }
        }
        .task {
            guard DataScannerViewController.isSupported else {
                scanningAvailable = false
                return
            }
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            scanningAvailable = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                && DataScannerViewController.isAvailable
        }
        .task(id: pending) {
            guard let board = pending else { return }
            do {
                try await AgStatusAPI.validate(board)
                guard !Task.isCancelled, pending == board else { return }
                store.adopt(board)
                dismiss()
            } catch {
                guard !Task.isCancelled, pending == board else { return }
                withMotion { hint = error.localizedDescription }
                pending = nil
            }
        }
    }

    // MARK: - Live scanner

    private var scannerBody: some View {
        ZStack(alignment: .bottom) {
            QRScannerRepresentable(onScan: handleScanned) {
                pending = nil
                scanningAvailable = false
            }
            .ignoresSafeArea()

            LinearGradient(
                colors: [.clear, .black.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 180)
            .allowsHitTesting(false)

            ViewThatFits(in: .vertical) {
                statusHint
                ScrollView { statusHint }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
    }

    @ViewBuilder
    private var statusHint: some View {
        VStack(spacing: 10) {
            if pending != nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking board…")
                }
                .foregroundStyle(Theme.textPrimary)
            } else if let hint {
                Label(hint, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.color(for: .testing))
                Button("Paste board link") { enteringLink = true }
                    .frame(minHeight: 44)
                    .foregroundStyle(Theme.accent)
            } else {
                Text("Point your camera at the setup QR code shown on your computer.")
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.black.opacity(0.55))
        )
    }

    private func handleScanned(_ payload: String) {
        guard pending == nil, scanningAvailable == true, !enteringLink else { return }
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let board = AgStatusAPI.parseBoardURL(url) else {
            withMotion { hint = "Scan the AgStatus setup QR code shown on your computer." }
            return
        }
        hint = nil
        pending = board
    }
}

// MARK: - VisionKit wrapper

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onUnavailable: () -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onScan = onScan
        context.coordinator.onUnavailable = onUnavailable
        if !scanner.isScanning {
            do {
                try scanner.startScanning()
            } catch {
                // A camera may become unavailable after the initial check.
                // Leave the representable update before switching views.
                Task { @MainActor in onUnavailable() }
            }
        }
    }

    static func dismantleUIViewController(
        _ scanner: DataScannerViewController,
        coordinator: Coordinator
    ) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan, onUnavailable: onUnavailable)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Void
        var onUnavailable: () -> Void

        init(onScan: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) {
            self.onScan = onScan
            self.onUnavailable = onUnavailable
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
        ) {
            onUnavailable()
        }

        // A code that stays in frame only fires didAdd once; if its first
        // validation failed (server briefly down), didUpdate + a cooldown
        // lets the same code retry without the user re-aiming the camera.
        private var lastPayload: String?
        private var lastPayloadAt: Date = .distantPast

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            handle(addedItems)
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didUpdate updatedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            handle(updatedItems)
        }

        private func handle(_ items: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item,
                   let payload = barcode.payloadStringValue {
                    let now = Date()
                    if payload == lastPayload, now.timeIntervalSince(lastPayloadAt) < 3 {
                        return // same code, still cooling down from the last attempt
                    }
                    lastPayload = payload
                    lastPayloadAt = now
                    onScan(payload)
                    return
                }
            }
        }
    }
}
