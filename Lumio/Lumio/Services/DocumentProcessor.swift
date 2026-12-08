import Foundation
import PDFKit
import Vision
import UIKit

/// Liest Text aus PDFs, Fotos und Scans – komplett auf dem Gerät.
/// Textbasierte PDF-Seiten werden direkt geparst, gescannte Seiten und Bilder per Apple Vision (OCR) erkannt.
struct ExtractedPage {
    let number: Int
    let text: String
    let usedOCR: Bool
}

enum DocumentProcessor {

    /// - Parameter progress: (0…1, verwendet OCR?)
    static func extractPages(from url: URL, kind: DocumentKind,
                             progress: @escaping (Double, Bool) -> Void) async throws -> [ExtractedPage] {
        switch kind {
        case .pdf:
            return try await extractPDF(url: url, progress: progress)
        case .image:
            progress(0.1, true)
            guard let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage else {
                throw ProcessingError.unreadable
            }
            let text = try await recognizeText(in: cg, orientation: image.imageOrientation.cgOrientation)
            progress(1, true)
            return [ExtractedPage(number: 1, text: TextQuality.clean(text), usedOCR: true)]
        case .text:
            let text = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) ?? ""
            progress(1, false)
            return paginate(text)
        }
    }

    enum ProcessingError: LocalizedError {
        case unreadable, empty
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Die Datei konnte nicht geöffnet werden."
            case .empty: return "In der Datei wurde kein Text gefunden."
            }
        }
    }

    private static func extractPDF(url: URL, progress: @escaping (Double, Bool) -> Void) async throws -> [ExtractedPage] {
        guard let pdf = PDFDocument(url: url) else { throw ProcessingError.unreadable }
        var pages: [ExtractedPage] = []
        let count = pdf.pageCount
        for i in 0..<count {
            try Task.checkCancellation()
            guard let page = pdf.page(at: i) else { continue }
            let parsed = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedQuality = TextQuality.score(parsed)
            // Wenig Text oder eine kaputte eingebettete Textebene (häufig bei gescannten PDFs)
            // → Seite selbst rendern und mit Apple Vision neu erkennen, dann die bessere Fassung nehmen.
            if parsed.count < 40 || parsedQuality < 0.6, let cg = render(page: page) {
                progress(Double(i) / Double(max(count, 1)), true)
                let ocr = (try? await recognizeText(in: cg, orientation: .up)) ?? ""
                let ocrQuality = TextQuality.score(ocr)
                let useOCR = ocr.count > 20 && (parsed.count < 40 || ocrQuality > parsedQuality)
                let text = TextQuality.clean(useOCR ? ocr : parsed)
                pages.append(ExtractedPage(number: i + 1, text: text, usedOCR: useOCR))
            } else {
                progress(Double(i) / Double(max(count, 1)), false)
                pages.append(ExtractedPage(number: i + 1, text: TextQuality.clean(parsed), usedOCR: false))
            }
        }
        progress(1, false)
        return pages
    }

    /// Rendert eine PDF-Seite als Bild. `thumbnail(of:for:)` berücksichtigt auch gedrehte Seiten,
    /// sonst liefert die Texterkennung bei Querformat-Scans nur Buchstabensalat.
    static func render(page: PDFPage, maxDimension: CGFloat = 2600) -> CGImage? {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let rotated = page.rotation % 180 != 0
        let w = rotated ? box.height : box.width
        let h = rotated ? box.width : box.height
        let scale = min(4, maxDimension / max(w, h))
        let image = page.thumbnail(of: CGSize(width: w * scale, height: h * scale), for: .cropBox)
        // Auf weißen Hintergrund legen (transparente PDFs erkennt Vision schlechter)
        let size = image.size
        let flat = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return flat.cgImage
    }

    /// Texterkennung mit Apple Vision (Deutsch + Englisch, genaue Erkennung).
    static func recognizeText(in image: CGImage, orientation: CGImagePropertyOrientation) async throws -> String {
        try await Task.detached(priority: .userInitiated) { () throws -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["de-DE", "en-US"]
            request.revision = VNRecognizeTextRequestRevision3
            let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
            try handler.perform([request])
            let observations: [VNRecognizedTextObservation] = request.results ?? []
            // Nach Position sortieren: oben → unten, links → rechts
            let sorted = observations.sorted { a, b in
                let dy = a.boundingBox.midY - b.boundingBox.midY
                if abs(dy) > 0.012 { return dy > 0 }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    /// Teilt reinen Text in "Seiten" à ca. 3000 Zeichen.
    static func paginate(_ text: String) -> [ExtractedPage] {
        let paragraphs = text.components(separatedBy: "\n\n")
        var pages: [ExtractedPage] = []
        var current = ""
        for p in paragraphs {
            if current.count + p.count > 3000, !current.isEmpty {
                pages.append(ExtractedPage(number: pages.count + 1, text: current, usedOCR: false))
                current = ""
            }
            current += p + "\n\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pages.append(ExtractedPage(number: pages.count + 1, text: current, usedOCR: false))
        }
        return pages
    }

    /// JPEG-Vorschau (Base64) für optionale Bildanalyse mit einem Vision-Modell.
    static func jpegBase64(for url: URL, kind: DocumentKind, pageIndex: Int = 0, maxDimension: CGFloat = 1280) -> String? {
        var cg: CGImage?
        switch kind {
        case .pdf:
            if let pdf = PDFDocument(url: url), let page = pdf.page(at: pageIndex) {
                cg = render(page: page, maxDimension: maxDimension)
            }
        case .image:
            if let img = UIImage(contentsOfFile: url.path) {
                let scale = min(1, maxDimension / max(img.size.width, img.size.height))
                let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                cg = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
            }
        case .text:
            return nil
        }
        guard let cg else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)?.base64EncodedString()
    }

    /// Erstes Seitenbild als Vorschau.
    static func thumbnail(for url: URL, kind: DocumentKind, size: CGSize = CGSize(width: 120, height: 160)) -> UIImage? {
        switch kind {
        case .pdf:
            guard let pdf = PDFDocument(url: url), let page = pdf.page(at: 0) else { return nil }
            return page.thumbnail(of: size, for: .mediaBox)
        case .image:
            guard let img = UIImage(contentsOfFile: url.path) else { return nil }
            return img.preparingThumbnail(of: size) ?? img
        case .text:
            return nil
        }
    }
}

extension UIImage.Orientation {
    var cgOrientation: CGImagePropertyOrientation {
        switch self {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
