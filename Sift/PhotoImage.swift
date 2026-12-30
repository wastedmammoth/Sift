import Photos
import SwiftUI

struct PhotoImage: View {
    let asset: PHAsset
    let size: CGSize
    var fill = false

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.11)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                ProgressView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: asset.localIdentifier) {
            let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
            for await next in PhotoLibrary.images(for: asset, pixelSize: pixels, fill: fill) {
                image = next
            }
        }
    }
}
