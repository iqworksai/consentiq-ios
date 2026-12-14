import SwiftUI
import CoreImage

enum LinkCode {
    /// A QR code for `text`, one module per pixel; scale it up with interpolation off.
    static func image(for text: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: output.extent)
    }
}

/// A link shown as a code to scan with a phone and as its address, for screens that open no browser.
struct LinkCodeView: View {
    let url: URL
    let caption: String?
    var side: CGFloat = 280

    var body: some View {
        VStack(spacing: 16) {
            if let image = LinkCode.image(for: url.absoluteString) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: side, height: side)
                    .padding(16)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            Text(url.absoluteString)
                .font(.caption)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
    }
}
