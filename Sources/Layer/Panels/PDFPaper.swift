import AppKit
import LayerCore
import SwiftUI

/// Draw only the page the user is looking at, with a bounded raster size.
/// Neither the image nor any PDF text enters the library or search index.
enum PDFRaster {
    struct Rendered: @unchecked Sendable {
        let picture: CGImage
        let count: Int
    }
    static func render(_ lease: FileLease, pageNumber: Int, maxEdge: Double = 1800) throws -> Rendered {
        defer { withExtendedLifetime(lease) {} }
        guard let document = CGPDFDocument(lease.url as CFURL) else {
            throw LayerError("无法显示此 PDF，请打开原件查看。")
        }
        if document.isEncrypted && !document.isUnlocked { throw LayerError("这份 PDF 需要密码，请打开原件查看。") }
        guard pageNumber <= document.numberOfPages, let page = document.page(at: pageNumber) else {
            throw LayerError("找不到该页，请重新打开原件。")
        }
        let crop = page.getBoxRect(.cropBox).standardized
        let portrait = page.rotationAngle % 180 == 0
        let original = CGSize(width: portrait ? crop.width : crop.height, height: portrait ? crop.height : crop.width)
        guard original.width.isFinite, original.height.isFinite, original.width > 0, original.height > 0 else {
            throw LayerError("页面尺寸不正确，请打开原件查看。")
        }
        let ratio = maxEdge / max(original.width, original.height)
        guard ratio.isFinite, ratio > 0 else { throw LayerError("无法计算页面比例。") }
        let width = max(1, Int((original.width * ratio).rounded())),
            height = max(1, Int((original.height * ratio).rounded()))
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else {
            throw LayerError("暂时无法准备页面，请打开原件查看。")
        }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(area)
        ctx.scaleBy(x: ratio, y: ratio)
        ctx.concatenate(
            page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: original),
                rotate: 0, preserveAspectRatio: true))
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { throw LayerError("暂时无法显示这一页。") }
        return Rendered(picture: image, count: document.numberOfPages)
    }
}
