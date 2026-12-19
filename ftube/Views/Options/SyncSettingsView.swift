import SwiftUI

/// Options → Sync Across TVs: the ftube-sync server that shares profiles, histories, kids'
/// screen time and the household settings between every TV, and what this TV is called on the
/// web page.
struct SyncSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var sync = SyncEngine.shared

    @State private var urlDraft = ""
    @State private var tokenDraft = ""
    @State private var nameDraft = ""
    @State private var testState: TestState = .idle

    enum TestState: Equatable {
        case idle, testing, ok(String), failed(String)
    }

    var body: some View {
        Form {
            Section("Sync Server") {
                TextField("e.g. 192.168.1.118:3100", text: $urlDraft)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                TextField("Token", text: $tokenDraft)
                    .autocorrectionDisabled()
                Button {
                    Task { await saveAndTest() }
                } label: {
                    Label("Save & Test", systemImage: "checkmark.circle")
                }
                testRow
                Text("Every TV pointed at the same server shares profiles and PINs, watch history, where you left off, saved and liked videos, followed and blocked channels, the kids' approved channels and their daily screen time — 45 minutes means 45 minutes across all TVs. The servers and keys in Options are shared too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("This TV") {
                TextField("Name", text: $nameDraft)
                    .autocorrectionDisabled()
                Button {
                    settings.tvName = nameDraft.trimmingCharacters(in: .whitespaces)
                    sync.restartListening()
                } label: {
                    Label("Save Name", systemImage: "tv")
                }
                .disabled(nameDraft.trimmingCharacters(in: .whitespaces) == settings.tvName)
                if let url = sync.serverURL {
                    Text("Open \(url.absoluteString) in a browser to search, manage profiles and play things on this TV — it's listed as “\(sync.tvName)” while fTube is open.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if sync.isEnabled {
                Section("Status") {
                    LabeledContent("Last sync") {
                        Text(sync.status.lastSuccess.map(Self.ago) ?? "Not yet")
                    }
                    LabeledContent("Waiting to send", value: "\(sync.status.pending)")
                    if let error = sync.status.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Button {
                        Task { await sync.syncNow() }
                    } label: {
                        Label(sync.status.syncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(sync.status.syncing)
                }
            }
        }
        .navigationTitle("Sync Across TVs")
        .onAppear {
            urlDraft = settings.syncURL
            tokenDraft = settings.syncToken
            nameDraft = settings.tvName.isEmpty ? sync.tvName : settings.tvName
        }
    }

    @ViewBuilder
    private var testRow: some View {
        switch testState {
        case .idle: EmptyView()
        case .testing: Label("Testing…", systemImage: "hourglass").foregroundStyle(.secondary)
        case let .ok(detail): Label(detail, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(detail): Label(detail, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private func saveAndTest() async {
        let url = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty {
            settings.syncURL = ""
            settings.syncToken = token
            testState = .ok("Sync is off on this TV")
            return
        }
        testState = .testing
        switch await sync.test(address: url, token: token) {
        case let .success(records):
            let changed = ServerURL.parse(url) != ServerURL.parse(settings.syncURL)
            settings.syncURL = url
            settings.syncToken = token
            if changed { sync.serverChanged() } else { sync.restartListening() }
            sync.start()
            sync.requestSync()
            testState = .ok("Connected — \(records) records on the server")
        case let .failure(error):
            testState = .failed(error.localizedDescription)
        }
    }

    private static func ago(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 10 { return "Just now" }
        if seconds < 60 { return "\(seconds) seconds ago" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
