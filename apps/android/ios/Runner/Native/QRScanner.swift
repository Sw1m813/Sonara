import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import VisionKit

struct QRCode: View {
    let text: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .padding(18).background(.white, in: .rect(cornerRadius: 16))
                    .accessibilityLabel("QR Code")
            } else {
                Image(systemName: "qrcode").font(.largeTitle).accessibilityLabel("QR Code")
            }
        }
        .task(id: text) {
            guard text.utf8.count < 2_500 else { image = nil; return }
            let result = await Task.detached {
                let code = CIFilter.qrCodeGenerator()
                code.message = Data(text.utf8)
                code.correctionLevel = "M"
                guard let raw = code.outputImage else { return nil as CGImage? }
                let scaled = raw.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
                return CIContext().createCGImage(scaled, from: scaled.extent)
            }.value
            if !Task.isCancelled { image = result.map { UIImage(cgImage: $0) } }
        }
    }
}

struct QRScanner: View {
    @Environment(\.dismiss) private var dismiss
    var onScan: (String) -> Void
    @State private var authorized = false
    @State private var unavailable = false

    var body: some View {
        Group {
            if unavailable {
                ContentUnavailableView("Camera Unavailable", systemImage: "camera",
                    description: Text("Allow camera access in Settings or paste the pairing link instead."))
            } else if authorized {
                CameraScanner(onScan: { value in onScan(value); dismiss() }, unavailable: { unavailable = true })
            } else { ProgressView() }
        }
        .navigationTitle("Scan Pairing Code").navigationBarTitleDisplayMode(.inline)
        .task {
            guard DataScannerViewController.isSupported,
                  await AVCaptureDevice.requestAccess(for: .video),
                  DataScannerViewController.isAvailable else { unavailable = true; return }
            authorized = true
        }
    }
}

private struct CameraScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let unavailable: () -> Void

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: CameraScanner
        var finished = false
        init(_ parent: CameraScanner) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let payload = code.payloadStringValue {
                    finished = true
                    dataScanner.stopScanning()
                    parent.onScan(payload)
                    return
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.unavailable()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() }
            catch { unavailable() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
        controller.delegate = nil
    }
}
