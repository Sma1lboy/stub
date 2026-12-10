import SwiftUI
import UniformTypeIdentifiers

/// In-app feedback becomes a GitHub issue through the relay in relay/ (a bot token there, so no GitHub
/// account is needed). If the relay fails, the prefilled issues/new page is the fallback for people with one.
enum Feedback {
    static let repo = "Sma1lboy/stub"
    static var relay: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "StubFeedbackURL") as? String).flatMap(URL.init(string:))
    }

    struct Payload: Codable, Equatable {
        var text: String
        var screenshot: String? // base64 PNG
        var version: String
        var os: String
    }

    static func payload(text: String, png: Data?) -> Payload {
        Payload(text: text.trimmingCharacters(in: .whitespacesAndNewlines), screenshot: png?.base64EncodedString(),
                version: Updates.version, os: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    /// POSTs to the relay. 201 → `{"id", "url"}` (issue filed); 202 → `{"id"}` (saved, issue not filed yet): url is nil.
    static func send(_ p: Payload, to relay: URL, session: URLSession = .shared) async throws -> URL? {
        var req = URLRequest(url: relay, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(p)
        let (data, resp) = try await session.data(for: req)
        guard [201, 202].contains((resp as? HTTPURLResponse)?.statusCode) else { throw URLError(.badServerResponse) }
        struct Reply: Decodable { let url: URL? }
        return try JSONDecoder().decode(Reply.self, from: data).url
    }

    static func newIssueURL(_ p: Payload) -> URL {
        var c = URLComponents(string: "https://github.com/\(repo)/issues/new")!
        c.queryItems = [
            .init(name: "labels", value: "feedback"),
            .init(name: "title", value: String(p.text.prefix(60).split(separator: "\n").first ?? "")),
            .init(name: "body", value: "\(p.text)\n\n---\nStub \(p.version) · macOS \(p.os)"),
        ]
        return c.url!
    }

    static func png(_ image: NSImage) -> Data? {
        image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }
}

struct FeedbackSection: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.openURL) private var openURL
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var text = ""
    @State private var image: NSImage?
    @State private var status = Status.idle

    private enum Status: Equatable { case idle, sending, sent(URL?), failed }

    var body: some View {
        Section("feedback.title") {
            TextEditor(text: $text)
                .frame(height: 72)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("feedback.placeholder").foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
            HStack(alignment: .top) {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit().frame(height: 72)
                        .accessibilityLabel(Text("feedback.screenshot"))
                }
                VStack(alignment: .leading) {
                    Button("feedback.pick", action: pick)
                    if image != nil { Button("feedback.remove") { image = nil } }
                }
                Spacer()
            }
            Text("feedback.public").font(.caption).foregroundStyle(.secondary)
            HStack {
                switch status {
                case .idle: EmptyView()
                case .sending: ProgressView().controlSize(.small)
                case .sent(let url?): Link("feedback.sent", destination: url)
                case .sent(nil): Text("feedback.received").foregroundStyle(.secondary)
                case .failed:
                    Text("feedback.failed").foregroundStyle(.red)
                    Button("feedback.github", action: fallback)
                }
                Spacer()
                Button("feedback.send", action: send)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || status == .sending)
            }
        }
        .onAppear { if text.isEmpty { image = Exporter.image(store: store, app: app, style: paper) } }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) { image = img }
    }

    private func send() {
        let p = Feedback.payload(text: text, png: image.flatMap(Feedback.png))
        guard let relay = Feedback.relay else { return status = .failed }
        status = .sending
        Task {
            do {
                status = .sent(try await Feedback.send(p, to: relay))
                text = ""
            } catch { status = .failed }
        }
    }

    /// issues/new can't carry an attachment, so the screenshot goes on the clipboard for a ⌘V into the page.
    private func fallback() {
        if let image {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
        }
        openURL(Feedback.newIssueURL(Feedback.payload(text: text, png: nil)))
    }
}
