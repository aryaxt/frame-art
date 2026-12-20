import Foundation

/// The Frame's art channel speaks JSON over a secure WebSocket on port 8002.
/// Requests are `ms.channel.emit` messages whose `data` is itself a JSON string;
/// answers arrive as `d2d_service_message` events whose `data` is again a JSON string.
/// This mirrors what samsungtvws does for frameart/tv.py.
public enum ArtProtocol {
    public static let endpoint = "com.samsung.art-app"
    public static let myPhotos = "MY-C0002"

    static let channelConnect = "ms.channel.connect"
    static let channelReady = "ms.channel.ready"
    static let unauthorized = "ms.channel.unauthorized"
    static let d2d = "d2d_service_message"
    static let ignoredAtStartup: Set<String> = ["ed.edenTV.update", "ms.voiceApp.hide", "ms.remote.touchEnable", "ms.remote.touchDisable"]

    /// wss://<ip>:8002/api/v2/channels/com.samsung.art-app?name=<base64 name>&token=<token>
    public static func url(host: String, name: String, token: String?) -> URL {
        var c = URLComponents()
        c.scheme = "wss"
        c.host = host
        c.port = 8002
        c.path = "/api/v2/channels/\(endpoint)"
        // Encode everything but unreserved characters, so base64's "+", "/" and "=" survive (as samsungtvws does).
        let enc: (String) -> String = { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? $0 }
        var q = [URLQueryItem(name: "name", value: enc(Data(name.utf8).base64EncodedString()))]
        if let token, !token.isEmpty { q.append(URLQueryItem(name: "token", value: enc(token))) }
        c.percentEncodedQueryItems = q
        return c.url!
    }

    /// The text frame for one art request. `id` and `request_id` both carry the request's uuid.
    public static func request(_ name: String, id: String, params: [String: JSONValue] = [:]) -> String {
        var data = params
        data["request"] = .string(name)
        data["id"] = .string(id)
        data["request_id"] = .string(id)
        let outer: JSONValue = .object([
            "method": "ms.channel.emit",
            "params": .object(["event": "art_app_request", "to": "host", "data": .string(JSONValue.object(data).serialized())]),
        ])
        return outer.serialized()
    }

    /// One message from the TV. Binary frames can be JSON followed by a binary tail (old 0.97 API).
    public struct Frame: Sendable, Equatable {
        public var event: String
        public var body: JSONValue
        public var binary: Data?

        /// The decoded `data` of a d2d_service_message, if this is one.
        public var d2dPayload: JSONValue? {
            guard event == ArtProtocol.d2d else { return nil }
            return body["data"]?.objectOrEncoded
        }
    }

    public static func decode(text: String) throws -> Frame {
        let body = try JSONValue.parse(text)
        return Frame(event: body["event"]?.string ?? "*", body: body, binary: nil)
    }

    public static func decode(binary: Data) throws -> Frame {
        if let body = try? JSONValue.parse(binary) {
            return Frame(event: body["event"]?.string ?? "*", body: body, binary: nil)
        }
        // JSON object first, then raw bytes. Find where the object ends by counting braces.
        let bytes = [UInt8](binary)
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")) else { throw FrameError.badResponse("binary frame without JSON") }
        var depth = 0, end: Int?
        for i in start..<bytes.count {
            if bytes[i] == UInt8(ascii: "{") { depth += 1 }
            if bytes[i] == UInt8(ascii: "}") { depth -= 1; if depth == 0 { end = i + 1; break } }
        }
        guard let end else { throw FrameError.badResponse("binary frame with unterminated JSON") }
        let body = try JSONValue.parse(Data(bytes[start..<end]))
        var tail = Data(bytes[end...])
        if tail.first == UInt8(ascii: "\n") { tail = tail.dropFirst() }
        return Frame(event: body["event"]?.string ?? "*", body: body, binary: tail.isEmpty ? nil : Data(tail))
    }

    /// Header that precedes image bytes on the D2D socket: 4-byte big-endian length, then JSON.
    public static func d2dHeader(fileLength: Int, fileType: String, secKey: String) -> Data {
        let header: JSONValue = .object([
            "num": 0, "total": 1, "fileLength": .number(Double(fileLength)),
            "fileName": "image", "fileType": .string(fileType), "secKey": .string(secKey), "version": "0.0.1",
        ])
        let json = Data(header.serialized().utf8)
        var len = UInt32(json.count).bigEndian
        return Data(bytes: &len, count: 4) + json
    }

    /// Old firmware (art API 0.97): one binary WebSocket frame = 2-byte length + header JSON + image bytes.
    public static func inlineUpload(id: String, matte: String, fileType: String, image: Data) -> Data {
        let inner: JSONValue = ["request": "send_image", "file_type": .string(fileType), "matte_id": .string(matte), "id": .string(id)]
        let outer: JSONValue = ["method": "ms.channel.emit",
                                "params": ["data": .string(inner.serialized()), "to": "host", "event": "art_app_request"]]
        let header = Data(outer.serialized().utf8)
        var len = UInt16(header.count).bigEndian
        return Data(bytes: &len, count: 2) + header + image
    }
}

/// Where to send image bytes, as the TV describes it in `conn_info`.
public struct ConnInfo: Sendable, Equatable {
    public var ip: String
    public var port: Int
    public var key: String
    public var secured: Bool

    init(_ payload: JSONValue) throws {
        guard let c = payload["conn_info"]?.objectOrEncoded,
              let ip = c["ip"]?.string, let port = c["port"]?.int, let key = c["key"]?.string
        else { throw FrameError.uploadFailed("the TV didn't say where to send the image") }
        self.ip = ip
        self.port = port
        self.key = key
        self.secured = c["secured"]?.bool ?? false
    }

    public init(ip: String, port: Int, key: String, secured: Bool) {
        self.ip = ip; self.port = port; self.key = key; self.secured = secured
    }
}
