import SwiftData
import SwiftUI
import UIKit

/// Launch-only capture harness. It renders the production SwiftUI screens against
/// the preview-only in-memory container and writes screenshots into app Documents.
@MainActor
struct StoreShotCaptureHost: View {
    @Environment(\.modelContext) private var modelContext
    @State private var locale = Locale(identifier: "zh-Hans")
    @State private var didStart = false

    private let variants: [(filePrefix: String, sampleLanguage: String, uiLocale: String)] = [
        ("zh-Hans", "zh-Hans", "zh-Hans"),
        ("en-US", "en-US", "en_US"),
        ("fr-FR", "fr-FR", "fr_FR")
    ]
    private let tabs: [(index: Int, filename: String)] = [
        (1, "01-quadrants"),
        (0, "02-timeline"),
        (2, "03-list")
    ]

    var body: some View {
        MainView()
            .environment(\.locale, locale)
            .task {
                guard !didStart else { return }
                didStart = true
                await captureAllScreens()
            }
    }

    private func captureAllScreens() async {
        let output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FQShots-765", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            for variant in variants {
                try PreviewData.populate(modelContext, language: variant.sampleLanguage)
                locale = Locale(identifier: variant.uiLocale)
                try await Task.sleep(for: .seconds(1.5))

                for tab in tabs {
                    NotificationCenter.default.post(name: .storeShotSelectTab, object: tab.index)
                    try await Task.sleep(for: .seconds(1.5))
                    let name = "\(variant.filePrefix)_\(tab.filename).png"
                    let url = output.appendingPathComponent(name)
                    try captureKeyWindow().write(to: url, options: .atomic)
                    NSLog("[StoreShotCapture] Saved %@", url.path)
                }
            }
        } catch {
            NSLog("[StoreShotCapture] Capture failed: %@", String(describing: error))
        }
    }

    private func captureKeyWindow() throws -> Data {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else {
            throw CaptureError.noWindow
        }

        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(window.screen.scale, 4)
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let data = image.pngData() else { throw CaptureError.encodingFailed }
        return data
    }

    private enum CaptureError: Error {
        case noWindow
        case encodingFailed
    }
}
