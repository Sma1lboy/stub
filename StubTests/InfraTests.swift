import XCTest
import SwiftUI
@testable import Stub

/// Answers every request with a canned reply and remembers the last request.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var reply: (Int, Data) = (201, Data())
    nonisolated(unsafe) static var last: (URLRequest, Data?)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        // URLSession moves httpBody into a stream before it reaches a protocol.
        var body: Data?
        if let s = request.httpBodyStream {
            s.open(); defer { s.close() }
            var d = Data(), buf = [UInt8](repeating: 0, count: 4096)
            while case let n = s.read(&buf, maxLength: buf.count), n > 0 { d.append(buf, count: n) }
            body = d
        }
        Self.last = (request, body)
        let resp = HTTPURLResponse(url: request.url!, statusCode: Self.reply.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.reply.1)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class InfraTests: XCTestCase {
    func testSparkleIsConfiguredButNotRunningInTests() {
        let info = Bundle.main.infoDictionary!
        XCTAssertEqual(URL(string: info["SUFeedURL"] as! String)?.scheme, "https")
        XCTAssertEqual(Data(base64Encoded: info["SUPublicEDKey"] as! String)?.count, 32, "Ed25519 public key")
        XCTAssertEqual(info["SUEnableInstallerLauncherService"] as? Bool, true, "a sandboxed app installs through the XPC launcher")
        XCTAssertFalse(Updates.updater.sessionInProgress)
        XCTAssertNotNil(Feedback.relay)
    }

    func testFeedbackPostsToRelayAndReturnsIssue() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: config)
        let relay = URL(string: "https://relay.test/feedback")!
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let p = Feedback.payload(text: "  撕纸动画卡住了 \n", png: png)
        XCTAssertEqual(p.text, "撕纸动画卡住了")

        StubProtocol.reply = (201, Data(#"{"url":"https://github.com/Sma1lboy/stub/issues/7"}"#.utf8))
        let url = try await Feedback.send(p, to: relay, session: session)
        XCTAssertEqual(url?.absoluteString, "https://github.com/Sma1lboy/stub/issues/7")
        let (req, body) = try XCTUnwrap(StubProtocol.last)
        XCTAssertEqual(req.httpMethod, "POST")
        let sent = try JSONDecoder().decode(Feedback.Payload.self, from: try XCTUnwrap(body))
        XCTAssertEqual(sent, p)
        XCTAssertEqual(Data(base64Encoded: sent.screenshot!), png)

        StubProtocol.reply = (202, Data(#"{"id":"x"}"#.utf8))
        let saved = try await Feedback.send(p, to: relay, session: session)
        XCTAssertNil(saved, "saved by the relay, no issue yet: still a success")

        StubProtocol.reply = (429, Data())
        do { _ = try await Feedback.send(p, to: relay, session: session); XCTFail("an error status must throw") } catch {}
    }

    /// Settings (with the update and feedback sections) lays out and draws; attached as `settings` for a look.
    func testRenderSettings() throws {
        let store = Store.demo()
        _ = PaperTexture.image(.thermal)
        let host = NSHostingView(rootView: SettingsView().environment(store).environment(AppState()))
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.5) // onAppear grabs the receipt image
        XCTAssertGreaterThan(host.fittingSize.height, 300)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let att = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        att.name = "settings"
        att.lifetime = .keepAlways
        add(att)
        let url = FileManager.default.temporaryDirectory.appending(path: "settings.png")
        try png.write(to: url)
        print("settings render:", url.path)
    }

    func testFallbackLinkIsPrefilled() throws {
        let p = Feedback.Payload(text: "第一行 & 标题\n细节", screenshot: nil, version: "1.0.0 (1)", os: "15.5")
        let c = try XCTUnwrap(URLComponents(url: Feedback.newIssueURL(p), resolvingAgainstBaseURL: false))
        let q = Dictionary(uniqueKeysWithValues: c.queryItems!.map { ($0.name, $0.value!) })
        XCTAssertEqual(c.path, "/Sma1lboy/stub/issues/new")
        XCTAssertEqual(q["title"], "第一行 & 标题")
        XCTAssertEqual(q["labels"], "feedback")
        XCTAssertTrue(q["body"]!.hasSuffix("Stub 1.0.0 (1) · macOS 15.5"))
    }
}
