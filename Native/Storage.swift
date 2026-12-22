import AppKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

typealias Payload = [String: Any]

struct NoteError: LocalizedError {
    var errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

final class Library: NSObject, WKURLSchemeHandler {
    let root: URL
    var assets: URL { root.appendingPathComponent("Assets", isDirectory: true) }
    var database: URL { root.appendingPathComponent("Notes.json") }
    private let fm = FileManager.default
    private var backedUp = false

    init(at root: URL) throws {
        self.root = root
        super.init()
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
    }

    func read() throws -> Payload? {
        guard fm.fileExists(atPath: database.path) else { return nil }
        let data = try Data(contentsOf: database)
        guard let state = try JSONSerialization.jsonObject(with: data) as? Payload,
              let notes = state["notes"] as? [Payload], !notes.isEmpty,
              notes.contains(where: { ($0["id"] as? String) == (state["current"] as? String) && $0["removed"] == nil })
        else { throw NoteError("无法读取现有便签，已保留原文件。") }
        return state
    }

    func save(_ state: Payload) throws {
        guard let notes = state["notes"] as? [Payload], !notes.isEmpty else { throw NoteError("便签数据为空") }
        let data = try JSONSerialization.data(withJSONObject: state, options: [.withoutEscapingSlashes])
        if !backedUp && fm.fileExists(atPath: database.path) {
            try Data(contentsOf: database).write(to: root.appendingPathComponent("Previous.json"), options: .atomic)
            backedUp = true
        }
        try data.write(to: database, options: .atomic)
    }

    func locate(_ id: String) throws -> URL {
        guard UUID(uuidString: id) != nil,
              let url = try fm.contentsOfDirectory(at: assets.appendingPathComponent(id),
                                includingPropertiesForKeys: nil).first(where: { $0.lastPathComponent != ".DS_Store" }) else {
            throw NoteError("找不到此附件")
        }
        return url
    }

    func attach(_ source: URL, image: Bool? = nil) throws -> Payload {
        let url = source.resolvingSymlinksInPath()
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw NoteError("请先将文件夹压缩成单个文件。")
        }
        return try store(name: url.lastPathComponent, image: image) { try fm.copyItem(at: url, to: $0) }
    }

    func store(name: String, image: Bool?, writer: (URL) throws -> Void) throws -> Payload {
        let id = UUID().uuidString
        let dir = assets.appendingPathComponent(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let base = (name as NSString).lastPathComponent
        let file = dir.appendingPathComponent(["", ".", "..", "/"].contains(base) ? "附件" : base)
        do {
            try writer(file)
            let info = try file.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
            var preview = false
            if image ?? (info.contentType?.conforms(to: .image) == true) {
                preview = CGImageSourceCreateWithURL(file as CFURL, nil) != nil
                if image == true && !preview { throw NoteError("无法预览这张图片，请改用附件插入。") }
            }
            return ["id": id, "name": file.lastPathComponent, "size": info.fileSize ?? 0, "image": preview]
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    // Preview only a downsampled bitmap. The original never needs to enter the web page.
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        do {
            guard let url = urlSchemeTask.request.url, url.host == "local" else { throw URLError(.badURL) }
            let file = try locate(url.lastPathComponent)
            let settings: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary),
                  let data = NSBitmapImageRep(cgImage: thumb).representation(using: .png, properties: [:])
            else { throw NoteError("图片预览不可用") }
            urlSchemeTask.didReceive(URLResponse(url: url, mimeType: "image/png", expectedContentLength: data.count, textEncodingName: nil))
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch { urlSchemeTask.didFailWithError(error) }
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    func exportMarkdown(_ content: String, to destination: URL) throws {
        let pattern = try NSRegularExpression(pattern: #"fuasset://local/([a-fA-F0-9-]{36})"#)
        var markdown = content
        let folder = destination.deletingPathExtension().lastPathComponent + "-附件"
        let output = destination.deletingLastPathComponent().appendingPathComponent(folder)
        for match in pattern.matches(in: content, range: NSRange(content.startIndex..., in: content)).reversed() {
            guard let range = Range(match.range, in: markdown), let idRange = Range(match.range(at: 1), in: markdown) else { continue }
            let id = String(markdown[idRange])
            let source = try locate(id)
            let fileName = id + (source.pathExtension.isEmpty ? "" : "." + source.pathExtension)
            try fm.createDirectory(at: output, withIntermediateDirectories: true)
            let copy = output.appendingPathComponent(fileName)
            if !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: source, to: copy) }
            let relative = folder + "/" + fileName
            markdown.replaceSubrange(range, with: relative.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_./"))) ?? relative)
        }
        try markdown.write(to: destination, atomically: true, encoding: .utf8)
    }
}
