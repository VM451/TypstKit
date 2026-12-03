import OSLog
import SwiftUI
import TypstKit

#if os(macOS)
typealias PlatformImage = NSImage
func swiftUIImage(_ image: PlatformImage) -> Image { Image(nsImage: image) }
#else
typealias PlatformImage = UIImage
func swiftUIImage(_ image: PlatformImage) -> Image { Image(uiImage: image) }
#endif
extension PlatformImage {
    convenience init?(pngData: Data) {
        self.init(data: pngData)
    }
}

private let log = Logger(subsystem: "dev.typstkit.TypstKitDemo", category: "validation")

@main
struct TypstKitDemoApp: App {
    var body: some Scene {
        WindowGroup {
            DemoView()
        }
    }
}

struct DemoView: View {
    @State private var status = "Compiling…"
    @State private var pageImage: PlatformImage?
    @State private var detail = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("TypstKit Demo")
                .font(.headline)
            Text(status)
                .font(.body)
            if let pageImage {
                swiftUIImage(pageImage)
                    .resizable()
                    .scaledToFit()
                    .border(Color.gray.opacity(0.3))
                    .padding()
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .task { await runCompile() }
    }

    private func runCompile() async {
        do {
            let compiler = try TypstCompiler()
            let source = """
            #set page(width: 300pt, height: 400pt, margin: 24pt)
            = TypstKit on iOS
            Compiled inside a native app — no CLI, no WASM.

            #lorem(30)

            $ sum_(i=1)^n i = (n(n+1)) / 2 $
            """
            await compiler.setSource(source, for: "main.typ")
            let start = ContinuousClock.now
            let result = await compiler.compile(main: "main.typ")
            let elapsed = ContinuousClock.now - start
            switch result {
            case .success(let document, let warnings):
                let pdf = try document.exportPDF(.init())
                let png = try document.renderPage(0, pixelsPerPoint: 2.0)
                log.info("TYPSTKIT-VALIDATION pages=\(document.pageCount) pdfBytes=\(pdf.count) pngBytes=\(png.count) warnings=\(warnings.count)")
                await MainActor.run {
                    status = "Compiled \(document.pageCount) page(s) in \(elapsed)"
                    detail = "PDF \(pdf.count / 1024) KB · PNG \(png.count / 1024) KB · \(warnings.count) warning(s) · Typst \(TypstKit.typstVersion)"
                    pageImage = PlatformImage(pngData: png)
                }
            case .failure(let diagnostics):
                log.error("TYPSTKIT-VALIDATION compile-failed \(diagnostics.map(\.message).joined(separator: " | "), privacy: .public)")
                await MainActor.run {
                    status = "Compile failed"
                    detail = diagnostics.map(\.message).joined(separator: "\n")
                }
            case .cancelled:
                await MainActor.run { status = "Cancelled" }
            }
        } catch {
            await MainActor.run {
                status = "Error"
                detail = String(describing: error)
            }
        }
    }
}
