import Foundation
import UniformTypeIdentifiers

struct ShelfFileInfo {
    let bytes: Int64?
    let isDirectory: Bool
    let isPreviewable: Bool

    static func read(_ url: URL) -> Self {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentTypeKey])
        let directory = values?.isDirectory == true
        let type = values?.contentType
        return Self(bytes: values?.isRegularFile == true ? values?.fileSize.map(Int64.init) : nil,
                    isDirectory: directory,
                    isPreviewable: !directory && (type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true))
    }
    var label: String {
        if isDirectory { return L10n.text("Folder") }
        return bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? L10n.text("Size unavailable")
    }
}

struct ShelfSizeSummary {
    let bytes: Int64
    let omittedCount: Int
    init(_ infos: [ShelfFileInfo]) {
        var total: Int64 = 0
        var omitted = 0
        for info in infos {
            guard let size = info.bytes, size >= 0 else { omitted += 1; continue }
            let sum = total.addingReportingOverflow(size)
            if sum.overflow { omitted += 1 } else { total = sum.partialValue }
        }
        bytes = total
        omittedCount = omitted
    }
    var label: String {
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return omittedCount == 0 ? size : L10n.format("%@ + uncounted items: %d", size, omittedCount)
    }
}
