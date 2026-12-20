// framekit: try FrameKit against a real Frame TV from a Mac.
//
//   swift run framekit discover
//   swift run framekit info <ip>
//   swift run framekit current <ip>
//   swift run framekit photos <ip>
//   swift run framekit send <ip> <file.jpg> [matte]     upload, show, confirm with get_current
//   swift run framekit show <ip> <content_id>
//   swift run framekit matte <ip> <content_id> <matte>
//   swift run framekit delete <ip> <content_id>...      only for pictures you uploaded yourself
//
// Tokens are kept in ~/Library/Application Support/Frame Art/framekit/.
import FrameKit
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
let tokens = FileTokenStore(dir: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Frame Art/framekit"))

func tv(_ ip: String) async -> FrameTV {
    let t = FrameTV(host: ip, tokens: tokens)
    await t.setLogger { print("  · \($0)") }
    return t
}

func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

do {
    switch args.first {
    case "discover":
        let start = Date()
        let found = await Discovery.discover()
        print("found \(found.count) Frame TV(s) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        for f in found { print("  \(f.ip)  \(f.name)  \(f.model)  \(f.firmware ?? "")") }
    case "info" where args.count == 2:
        guard let d = await Discovery.deviceInfo(args[1]) else { fail("no Frame TV answering at \(args[1])") }
        print(d)
        let t = await tv(args[1])
        print("art API", try await t.apiVersion())
        print("art mode", try await t.artModeOn() ? "on" : "off")
    case "current" where args.count == 2:
        print(try await tv(args[1]).current())
    case "photos" where args.count == 2:
        let ids = try await tv(args[1]).myPhotos()
        print("\(ids.count) in My Photos")
        print(ids.joined(separator: " "))
    case "send" where args.count >= 3:
        let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let t = await tv(args[1])
        let before = try await t.current()
        print("before:", before)
        let start = Date()
        let id = try await t.upload(jpeg: data, matte: args.count > 3 ? args[3] : "none")
        print("uploaded \(id) (\(data.count / 1024) KB) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        let now = try await t.show(id)
        print("confirmed on screen:", now)
    case "show" where args.count == 3:
        print("confirmed on screen:", try await tv(args[1]).show(args[2]))
    case "matte" where args.count == 4:
        let visible = try await tv(args[1]).changeMatte(args[2], to: args[3])
        print(visible ? "matte changed and redrawn" : "matte saved (picture isn't on screen)")
    case "delete" where args.count >= 3:
        try await tv(args[1]).delete(Array(args.dropFirst(2)))
        print("deleted \(args.count - 2)")
    default:
        fail("usage: framekit discover | info <ip> | current <ip> | photos <ip> | send <ip> <jpg> [matte] | show <ip> <id> | matte <ip> <id> <matte> | delete <ip> <id>...")
    }
} catch let e as FrameError {
    fail("error [\(e.kind)]: \(e)")
} catch {
    fail("error: \(error)")
}
