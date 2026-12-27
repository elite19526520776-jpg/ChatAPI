import UIKit
import ImageIO
import UniformTypeIdentifiers

// Unit coordinates are relative to the fitted image itself. Both the visible
// overlay and the PNG alpha mask use the same closed polygons.
struct PictureRegion: Sendable {
    var points: [CGPoint]
    var hasArea: Bool {
        guard let a = points.first, points.count >= 3 else { return false }
        var area: CGFloat = 0
        var previous = a
        for p in points.dropFirst() {
            area += (previous.x - a.x) * (p.y - a.y) - (previous.y - a.y) * (p.x - a.x)
            previous = p
        }
        return abs(area) > 0.00008
    }

    func path(in size: CGSize) -> CGPath {
        let result = CGMutablePath()
        for (i,p) in points.enumerated() {
            let point = CGPoint(x:p.x * size.width,y:p.y * size.height)
            if i == 0 { result.move(to:point) } else { result.addLine(to:point) }
        }
        result.closeSubpath()
        return result
    }
}

enum PictureRaster {
    static func type(_ bytes: Data) -> UTType {
        guard let src = CGImageSourceCreateWithData(bytes as CFData,nil),
              let name = CGImageSourceGetType(src) else { return .data }
        return UTType(name as String) ?? .data
    }

    private static func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size:size,format:format)
    }

    // Keep the preview oriented the same way as Quick Look and the editor.
    static func thumbnailForEditing(_ data: Data) async throws -> UIImage {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source,0,[
                  kCGImageSourceCreateThumbnailFromImageAlways:true,
                  kCGImageSourceCreateThumbnailWithTransform:true,
                  kCGImageSourceShouldCacheImmediately:true,
                  kCGImageSourceThumbnailMaxPixelSize:3072
              ] as CFDictionary) else { throw AppError("无法载入图片。") }
        return UIImage(cgImage:thumbnail)
    }

    private static func original(_ data: Data) throws -> UIImage {
        guard let src = CGImageSourceCreateWithData(data as CFData,nil),
              let meta = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w = meta[kCGImagePropertyPixelWidth] as? Int,
              let h = meta[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w*h <= 16_800_000,
              let image = UIImage(data:data,scale:1) else {
            throw AppError("局部编辑支持最长边 8192 像素、约 1680 万像素以内的图片。原图仍可下载。")
        }
        return image
    }

    private static func scaled(_ size: CGSize, longest: CGFloat) -> CGSize {
        let factor = min(1,longest / max(size.width,size.height))
        return CGSize(width:max(1,(size.width * factor).rounded()),height:max(1,(size.height * factor).rounded()))
    }

    static func inputs(_ data: Data, regions: [PictureRegion]) async throws -> (Data,Data) {
        try Task.checkCancellation()
        let image = try original(data)
        let size = scaled(image.size,longest:2048)
        let bounds = CGRect(origin:.zero,size:size)
        let png = renderer(size).pngData { _ in image.draw(in:bounds) }
        let mask = renderer(size).pngData { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            cg.setBlendMode(.clear)
            for region in regions {
                cg.addPath(region.path(in:size))
                cg.fillPath(using:.evenOdd)
            }
        }
        try Task.checkCancellation()
        return (png,mask)
    }

    static func merge(_ originalData: Data, replacement: Data?, regions: [PictureRegion]) async throws -> Data {
        try Task.checkCancellation()
        let image = try original(originalData)
        let size = image.size
        let bounds = CGRect(origin:.zero,size:size)
        let edited: UIImage
        if let replacement {
            guard let result = UIImage(data:replacement,scale:1) else { throw AppError("编辑接口未返回有效图片。") }
            edited = result
        } else {
            // Pixelation is local and never uploads an image.
            let tiny = scaled(size,longest:56)
            edited = renderer(tiny).image { _ in image.draw(in:CGRect(origin:.zero,size:tiny)) }
        }
        let png = renderer(size).pngData { ctx in
            image.draw(in:bounds)
            for region in regions {
                let cg = ctx.cgContext
                cg.saveGState()
                cg.addPath(region.path(in:size))
                cg.clip(using:.evenOdd)
                if replacement == nil { cg.interpolationQuality = .none }
                edited.draw(in:bounds)
                cg.restoreGState()
            }
        }
        try Task.checkCancellation()
        return png
    }

    static func uploadCopy(_ data: Data) async throws -> Data {
        let image = try original(data)
        let size = scaled(image.size,longest:1536)
        let jpeg = renderer(size).jpegData(withCompressionQuality:0.92) { ctx in
            let bounds = CGRect(origin:.zero,size:size)
            ctx.cgContext.setFillColor(UIColor.white.cgColor)
            ctx.fill(bounds)
            image.draw(in:bounds)
        }
        guard !jpeg.isEmpty, jpeg.count <= 10 * 1024 * 1024 else { throw AppError("图片太大，无法添加到输入框。") }
        return jpeg
    }
}
