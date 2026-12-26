import Foundation
import Darwin

/// Read-only WebDAV bridge exposing /sdcard over a loopback HTTP server so
/// Finder can mount the phone storage as a network volume.
final class PhoneStorageServer: @unchecked Sendable {
    private let serial: String
    private let adb = ADB.shared
    private var listenFD: Int32 = -1
    private var running = false
    private(set) var port: Int = 0
    private let acceptQueue = DispatchQueue(label: "AndroidConnection.PhoneStorage.accept")

    init(serial: String) {
        self.serial = serial
    }

    func start() -> Int? {
        guard !running else { return port }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            return nil
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            return nil
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard nameResult == 0 else {
            close(fd)
            return nil
        }
        listenFD = fd
        port = Int(UInt16(bigEndian: address.sin_port))
        running = true
        acceptQueue.async { [weak self] in self?.acceptLoop() }
        return port
    }

    func stop() {
        running = false
        if listenFD >= 0 {
            shutdown(listenFD, SHUT_RDWR)
            close(listenFD)
            listenFD = -1
        }
        port = 0
    }

    private func acceptLoop() {
        while running {
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if !running { break }
                usleep(50_000)
                continue
            }
            var one: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleConnection(client)
            }
        }
    }

    private func handleConnection(_ client: Int32) {
        var headerData = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while headerData.count < 65_536 {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { break }
            headerData.append(buffer, count: count)
            if headerData.range(of: Data("\r\n\r\n".utf8)) != nil { break }
        }
        guard let headerEnd = headerData.range(of: Data("\r\n\r\n".utf8)) else {
            close(client)
            return
        }
        let headerText = String(decoding: headerData[..<headerEnd.lowerBound], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            close(client)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            close(client)
            return
        }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let rawPath = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
        let decodedPath = rawPath.removingPercentEncoding ?? rawPath
        Task { [weak self] in
            guard let self else { return }
            let response = await self.makeResponse(method: method, path: decodedPath)
            self.send(response, to: client)
            close(client)
        }
    }

    private struct HTTPResponse {
        let status: Int
        let reason: String
        let headers: [String: String]
        let body: Data
    }

    private func send(_ response: HTTPResponse, to client: Int32) {
        var head = "HTTP/1.1 \(response.status) \(response.reason)\r\n"
        var headers = response.headers
        headers["Content-Length"] = "\(response.body.count)"
        headers["Connection"] = "close"
        headers["DAV"] = "1"
        headers["Server"] = "AndroidConnection-WebDAV"
        for (key, value) in headers {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let count = Darwin.send(client, base + sent, data.count - sent, 0)
                if count <= 0 { break }
                sent += count
            }
        }
    }

    private func remotePath(for requestPath: String) -> String? {
        let components = requestPath.split(separator: "/", omittingEmptySubsequences: true)
        if components.contains("..") { return nil }
        if components.isEmpty { return "/sdcard" }
        return "/sdcard/" + components.joined(separator: "/")
    }

    private func makeResponse(method: String, path: String) async -> HTTPResponse {
        switch method {
        case "OPTIONS":
            return HTTPResponse(
                status: 200, reason: "OK",
                headers: ["Allow": "OPTIONS, PROPFIND, GET, HEAD"],
                body: Data()
            )
        case "PROPFIND":
            return await propfind(path: path)
        case "GET", "HEAD":
            return await get(path: path, includeBody: method == "GET")
        default:
            return HTTPResponse(status: 405, reason: "Method Not Allowed", headers: [:], body: Data())
        }
    }

    private struct Entry {
        let name: String
        let isDirectory: Bool
        let size: Int
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func listDirectory(_ remote: String) async -> [Entry]? {
        let quoted = shellQuote(remote)
        let script = "cd \(quoted) 2>/dev/null && for f in * .[!.]*; do [ -e \"$f\" ] || continue; if [ -d \"$f\" ]; then printf 'D|0|%s\\n' \"$f\"; else printf 'F|%s|%s\\n' \"$(stat -c %s \"$f\" 2>/dev/null)\" \"$f\"; fi; done"
        guard let result = try? await adb.shell(script, serial: serial, timeout: 30), result.succeeded else {
            return nil
        }
        var entries: [Entry] = []
        for line in result.output.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let type = parts[0]
            let size = Int(parts[1]) ?? 0
            let name = String(parts[2])
            guard !name.isEmpty, name != ".", name != ".." else { continue }
            entries.append(Entry(name: name, isDirectory: type == "D", size: size))
        }
        return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func propfind(path: String) async -> HTTPResponse {
        let normalized = path.hasSuffix("/") ? path : path + "/"
        let remote = remotePath(for: normalized)
        guard let remote else {
            return HTTPResponse(status: 403, reason: "Forbidden", headers: [:], body: Data())
        }
        var responses = ""
        let href = percentEncodedHref(normalized, directory: true)
        responses += responseXML(href: href, isDirectory: true, size: 0)
        if let entries = await listDirectory(remote) {
            for entry in entries {
                let childHref = href + percentEncodedComponent(entry.name) + (entry.isDirectory ? "/" : "")
                responses += responseXML(href: childHref, isDirectory: entry.isDirectory, size: entry.size)
            }
        }
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
        \(responses)
        </D:multistatus>
        """
        return HTTPResponse(
            status: 207, reason: "Multi-Status",
            headers: ["Content-Type": "application/xml; charset=utf-8"],
            body: Data(xml.utf8)
        )
    }

    private func responseXML(href: String, isDirectory: Bool, size: Int) -> String {
        let date = Self.httpDate()
        let typeXML = isDirectory ? "<D:resourcetype><D:collection/></D:resourcetype>" : "<D:resourcetype/>"
        let sizeXML = isDirectory ? "" : "<D:getcontentlength>\(size)</D:getcontentlength>"
        return """
          <D:response>
            <D:href>\(xmlEscape(href))</D:href>
            <D:propstat>
              <D:prop>
                \(typeXML)
                <D:getlastmodified>\(date)</D:getlastmodified>
                \(sizeXML)
              </D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
          </D:response>
        """
    }

    private func get(path: String, includeBody: Bool) async -> HTTPResponse {
        let normalized = path.hasSuffix("/") ? path : path + "/"
        let remote = remotePath(for: normalized)
        guard let remote else {
            return HTTPResponse(status: 403, reason: "Forbidden", headers: [:], body: Data())
        }
        if let entries = await listDirectory(remote) {
            if !includeBody {
                return HTTPResponse(status: 200, reason: "OK", headers: ["Content-Type": "text/html; charset=utf-8"], body: Data())
            }
            var html = "<!doctype html><html><head><meta charset=\"utf-8\"><title>手机存储 \(htmlEscape(normalized))</title></head><body style=\"font-family:-apple-system;padding:24px\"><h2>手机存储 \(htmlEscape(normalized))</h2><ul>"
            if normalized != "/" {
                html += "<li><a href=\"../\">../</a></li>"
            }
            for entry in entries {
                let name = entry.name + (entry.isDirectory ? "/" : "")
                let href = percentEncodedComponent(entry.name) + (entry.isDirectory ? "/" : "")
                html += "<li><a href=\"\(xmlEscape(href))\">\(htmlEscape(name))</a></li>"
            }
            html += "</ul></body></html>"
            return HTTPResponse(status: 200, reason: "OK", headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(html.utf8))
        }
        // Not a directory: serve a file directly.
        let fileRemote = path.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        guard !fileRemote.isEmpty else {
            return HTTPResponse(status: 404, reason: "Not Found", headers: [:], body: Data())
        }
        let fullRemote = "/sdcard/" + fileRemote
        if !includeBody {
            let stat = try? await adb.shell("stat -c %s \(shellQuote(fullRemote))", serial: serial, timeout: 15)
            let size = Int(stat?.output.trimmed ?? "") ?? 0
            return HTTPResponse(status: 200, reason: "OK", headers: ["Content-Type": "application/octet-stream", "Content-Length": "\(size)"], body: Data())
        }
        guard let result = try? await adb.run(["exec-out", "cat", fullRemote], serial: serial, timeout: 300), result.succeeded else {
            return HTTPResponse(status: 404, reason: "Not Found", headers: [:], body: Data())
        }
        let contentType = Self.contentType(for: fullRemote)
        return HTTPResponse(status: 200, reason: "OK", headers: ["Content-Type": contentType], body: result.stdout)
    }

    private func percentEncodedComponent(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "?", with: "%3F")
            .replacingOccurrences(of: "#", with: "%23") ?? component
    }

    private func percentEncodedHref(_ path: String, directory: Bool) -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if components.isEmpty { return "/" }
        return "/" + components.map(percentEncodedComponent).joined(separator: "/") + (directory ? "/" : "")
    }

    private func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private func htmlEscape(_ value: String) -> String { xmlEscape(value) }

    private static func httpDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: Date())
    }

    private static func contentType(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "pdf": return "application/pdf"
        case "txt", "md", "log": return "text/plain; charset=utf-8"
        case "html", "htm": return "text/html; charset=utf-8"
        case "json": return "application/json"
        case "apk": return "application/vnd.android.package-archive"
        default: return "application/octet-stream"
        }
    }
}
