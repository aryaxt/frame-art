import Foundation
import Testing
@testable import FrameKit

@Suite struct ProtocolTests {
    @Test func urlCarriesBase64NameAndToken() {
        let url = ArtProtocol.url(host: "192.168.1.5", name: "FrameArt", token: "abc")
        #expect(url.absoluteString == "wss://192.168.1.5:8002/api/v2/channels/com.samsung.art-app?name=RnJhbWVBcnQ%3D&token=abc")
        #expect(!ArtProtocol.url(host: "192.168.1.5", name: "FrameArt", token: nil).absoluteString.contains("token"))
    }

    @Test func requestIsEmitWithNestedJSONString() throws {
        let text = ArtProtocol.request("select_image", id: "u1", params: ["content_id": "MY_F0001", "show": true])
        let outer = try JSONValue.parse(text)
        #expect(outer["method"]?.string == "ms.channel.emit")
        #expect(outer["params"]?["event"]?.string == "art_app_request")
        #expect(outer["params"]?["to"]?.string == "host")
        let inner = try JSONValue.parse(outer["params"]!["data"]!.string!)
        #expect(inner["request"]?.string == "select_image")
        #expect(inner["id"]?.string == "u1")
        #expect(inner["request_id"]?.string == "u1")
        #expect(inner["show"]?.bool == true)
    }

    @Test func binaryFrameWithTailSplits() throws {
        var data = Data(#"{"event":"d2d_service_message","data":"{\"event\":\"thumb\"}"}"#.utf8)
        data.append(0x0A)
        data.append(contentsOf: [0xFF, 0xD8, 0x00, 0x7B])
        let f = try ArtProtocol.decode(binary: data)
        #expect(f.event == "d2d_service_message")
        #expect(f.d2dPayload?["event"]?.string == "thumb")
        #expect(f.binary == Data([0xFF, 0xD8, 0x00, 0x7B]))
    }

    @Test func d2dHeaderIsLengthPrefixedJSON() throws {
        let h = ArtProtocol.d2dHeader(fileLength: 1234, fileType: "jpg", secKey: "k")
        let len = h.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        #expect(len == h.count - 4)
        let json = try JSONValue.parse(h.dropFirst(4))
        #expect(json["fileLength"]?.int == 1234)
        #expect(json["secKey"]?.string == "k")
        #expect(json["total"]?.int == 1)
    }

    @Test func connInfoAcceptsStringOrObject() throws {
        let s = try ConnInfo(["conn_info": .string(#"{"ip":"192.168.1.5","port":"40001","key":"K","secured":true}"#)])
        #expect(s == ConnInfo(ip: "192.168.1.5", port: 40001, key: "K", secured: true))
        let o = try ConnInfo(["conn_info": ["ip": "10.0.0.2", "port": 5, "key": "Z"]])
        #expect(o.secured == false)
    }

    @Test func mattesValidateLikeThePythonApp() throws {
        #expect(try Matte.validate(nil) == "none")
        #expect(try Matte.validate("") == "none")
        #expect(try Matte.validate("modern_warm") == "modern_warm")
        #expect(throws: FrameError.invalidMatte("modern_pink")) { try Matte.validate("modern_pink") }
        #expect(throws: FrameError.invalidMatte("warm")) { try Matte.validate("warm") }
    }

    @Test func onlyPrivateAddressesAreTrusted() {
        #expect(isPrivateIPv4("192.168.68.53"))
        #expect(isPrivateIPv4("10.1.2.3"))
        #expect(isPrivateIPv4("172.20.0.1"))
        #expect(!isPrivateIPv4("172.32.0.1"))
        #expect(!isPrivateIPv4("8.8.8.8"))
        #expect(!isPrivateIPv4("example.com"))
    }

    @Test func deviceInfoNeedsFrameSupport() {
        #expect(Discovery.parseDevice(["FrameTVSupport": "true", "name": "livingroom", "modelName": "QN75LS03"], ip: "1.2.3.4")?.name == "livingroom")
        #expect(Discovery.parseDevice(["FrameTVSupport": "false", "name": "x"], ip: "1.2.3.4") == nil)
        #expect(Discovery.hosts(around: "192.168.68.52").count == 253)
    }
}

@Suite struct FrameTVTests {
    /// A TV that answers the usual requests; `current` is what it shows.
    final class Screen: @unchecked Sendable { var current = "MY_F0001"; var artMode = "on"; var next = 100 }

    func makeTV(_ fake: FakeTV, tokens: TokenStore = MemoryTokenStore()) -> FrameTV {
        FrameTV(host: "192.168.1.5", tokens: tokens, transport: { fake }, d2d: fake)
    }

    func standard(_ screen: Screen, apiVersion: String = "2.03", failMatteUpload: Bool = false) -> (FakeTV, String, JSONValue) -> [WSMessage] {
        { fake, req, p in
            let id = p["request_id"]?.string
            switch req {
            case "api_version": return [FakeTV.d2d(id: id, event: "api_version", ["version": .string(apiVersion)])]
            case "get_artmode_status": return [FakeTV.d2d(id: id, event: "artmode_status", ["value": .string(screen.artMode)])]
            case "set_artmode_status": screen.artMode = p["value"]!.string!; return [FakeTV.d2d(id: id, event: "set_artmode_status")]
            case "get_current_artwork":
                return [FakeTV.d2d(id: id, event: "current_artwork", ["content_id": .string(screen.current), "category_id": "MY-C0002", "matte_id": "none"])]
            case "select_image":
                screen.current = p["content_id"]!.string!
                return [FakeTV.d2d(id: id, event: "select_image", ["is_shown": "Yes"])]
            case "send_image":
                if failMatteUpload, p["matte_id"]?.string != "none" { return [FakeTV.d2d(id: id, event: "error", ["error_code": "-7"])] }
                screen.next += 1
                let cid = "MY_F0\(screen.next)"
                fake.onD2D = { _ in [FakeTV.d2d(id: nil, event: "image_added", ["content_id": .string(cid)])] }
                return [FakeTV.event("ms.channel.clientConnect"),
                        FakeTV.d2d(id: id, event: "ready_to_use", ["conn_info": .string(#"{"ip":"192.168.1.5","port":"41000","key":"SEC","secured":false}"#)])]
            case "change_matte": return [FakeTV.d2d(id: id, event: "matte_changed")]
            case "set_slideshow_status": return [FakeTV.d2d(id: id, event: "slideshow_status")]
            default: return [FakeTV.d2d(id: id, event: "error", ["error_code": "-1"])]
            }
        }
    }

    @Test func pairingSavesTheToken() async throws {
        let store = MemoryTokenStore()
        let fake = FakeTV(respond: standard(Screen()))
        try await makeTV(fake, tokens: store).pair()
        #expect(store.token(for: "192.168.1.5") == "tok-1")
    }

    @Test func savedTokenIsSentOnNextConnect() async throws {
        let store = MemoryTokenStore()
        store.setToken("saved", for: "192.168.1.5")
        let fake = FakeTV(respond: standard(Screen()))
        try await makeTV(fake, tokens: store).pair()
        #expect(fake.connectURLs.first?.query?.contains("token=saved") == true)
    }

    @Test func deniedPairingThrows() async {
        let fake = FakeTV(onConnect: [FakeTV.event("ms.channel.unauthorized")], respond: standard(Screen()))
        await #expect(throws: FrameError.pairDenied) { try await makeTV(fake).pair() }
    }

    @Test func nobodyPressingAllowTimesOut() async {
        let fake = FakeTV(respond: standard(Screen()))
        fake.silentConnect = true
        let tv = makeTV(fake)
        await tv.setTimeouts(pair: 0.3)
        await #expect(throws: FrameError.pairTimeout) { try await tv.pair() }
    }

    @Test func uploadThenShowIsConfirmedByTheTV() async throws {
        let screen = Screen()
        screen.artMode = "off"
        let fake = FakeTV(respond: standard(screen))
        let tv = makeTV(fake)
        let jpeg = Data(repeating: 7, count: 5000)
        let id = try await tv.upload(jpeg: jpeg, matte: "modern_warm")
        #expect(id == "MY_F0101")
        let (info, bytes) = try #require(fake.d2dPayloads.first)
        #expect(info.port == 41000)
        #expect(bytes.suffix(5000) == jpeg)
        let send = try #require(fake.sent.first { $0.request == "send_image" })
        #expect(send.params["matte_id"]?.string == "modern_warm")
        #expect(send.params["file_size"]?.int == 5000)
        #expect(send.params["conn_info"]?["d2d_mode"]?.string == "socket")

        let shown = try await tv.show(id)
        #expect(shown.contentID == id)
        #expect(screen.artMode == "on")
        #expect(fake.sent.first { $0.request == "select_image" }?.params["category_id"]?.string == "MY-C0002")
    }

    @Test func refusedMatteFallsBackToNoneThenChangesMatte() async throws {
        let fake = FakeTV(respond: standard(Screen(), failMatteUpload: true))
        let id = try await makeTV(fake).upload(jpeg: Data(count: 10), matte: "shadowbox_black")
        #expect(id == "MY_F0101")
        let change = try #require(fake.sent.first { $0.request == "change_matte" })
        #expect(change.params["matte_id"]?.string == "shadowbox_black")
        #expect(change.params["content_id"]?.string == id)
    }

    @Test func showThatDoesNotStickIsReported() async {
        let fake = FakeTV(respond: { fake, req, p in
            let id = p["request_id"]?.string
            switch req {
            case "get_artmode_status": return [FakeTV.d2d(id: id, event: "artmode_status", ["value": "on"])]
            case "select_image": return [FakeTV.d2d(id: id, event: "select_image")]
            case "get_current_artwork": return [FakeTV.d2d(id: id, event: "current_artwork", ["content_id": "SAM-S0001"])]
            default: return []
            }
        })
        await #expect(throws: FrameError.showNotConfirmed(expected: "MY_F0009", actual: "SAM-S0001")) {
            try await makeTV(fake).show("MY_F0009")
        }
    }

    @Test func tvErrorsCarryTheCode() async {
        let fake = FakeTV(respond: { _, _, p in [FakeTV.d2d(id: p["request_id"]?.string, event: "error", ["error_code": "-9"])] })
        await #expect(throws: FrameError.tvError(request: "set_slideshow_status", code: "-9")) {
            try await makeTV(fake).setSlideshow(minutes: 15, shuffle: true)
        }
    }

    @Test func answersForOtherRequestsAreSkipped() async throws {
        let fake = FakeTV(respond: { _, _, p in
            [FakeTV.event("ms.channel.clientConnect"),
             FakeTV.d2d(id: "someone-else", event: "current_artwork", ["content_id": "WRONG"]),
             FakeTV.d2d(id: p["request_id"]?.string, event: "current_artwork", ["content_id": "RIGHT"])]
        })
        #expect(try await makeTV(fake).current().contentID == "RIGHT")
    }

    @Test func slideshowSendsMinutesAndShuffle() async throws {
        let fake = FakeTV(respond: standard(Screen()))
        let tv = makeTV(fake)
        try await tv.setSlideshow(minutes: 60, shuffle: true)
        try await tv.setSlideshow(minutes: 0, shuffle: false)
        let s = fake.sent.filter { $0.request == "set_slideshow_status" }
        #expect(s[0].params["value"]?.string == "60")
        #expect(s[0].params["type"]?.string == "shuffleslideshow")
        #expect(s[1].params["value"]?.string == "off")
        #expect(s[1].params["type"]?.string == "slideshow")
    }

    @Test func callsAreSerialised() async throws {
        let fake = FakeTV(respond: standard(Screen()))
        let tv = makeTV(fake)
        async let a = tv.current()
        async let b = tv.current()
        async let c = tv.artModeOn()
        let (x, y, z) = try await (a, b, c)
        #expect(x.contentID == "MY_F0001" && y.contentID == "MY_F0001" && z)
    }
}
