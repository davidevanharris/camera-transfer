import Foundation
import CoreImage

// Retouching and layers. In this first stage of the editor the recipe already holds them (so the
// format does not change later), but the tools that create them are not built yet: the renderer
// passes the image through unchanged.

enum PhotoEditRetouchRenderer {
    static func apply(_ operations: [PhotoEditRetouchOperation], to image: CIImage, scale: Double, options: PhotoEditRenderOptions) -> CIImage {
        image
    }
}

enum PhotoEditLayerRenderer {
    static func apply(_ layers: [PhotoEditLayer], over image: CIImage, scale: Double, options: PhotoEditRenderOptions) -> CIImage {
        image
    }
}
