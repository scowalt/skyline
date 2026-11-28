import SkylineCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var urlString = ""
    @State private var token = ""
    @State private var isSaving = false
    @State private var issue: String?
    @State private var isConfirmingDisconnect = false

    var body: some View {
        NavigationStack {
            Form {
                switch model.connection {
                case .demo:
                    Section {
                        Label("Demo mode shows sample flights. Relaunch without -demo to use your Worker.", systemImage: "sparkles")
                    }
                case .configured(let config):
                    Section("Worker") {
                        LabeledContent("URL", value: config.baseURL.host() ?? config.baseURL.absoluteString)
                        LabeledContent("Token", value: String(repeating: "•", count: 8) + config.token.suffix(4))
                        if let fetchedAt = model.fetchedAt {
                            LabeledContent("Last refresh") { Text(fetchedAt, style: .relative) }
                        }
                        Button("Disconnect", role: .destructive) { isConfirmingDisconnect = true }
                    }
                case .unconfigured:
                    connectSection
                }
                Section("Notifications") {
                    LabeledContent("Alerts", value: alertsLabel)
                    LabeledContent("Push registration", value: model.deviceRegistered ? "Registered" : "Not registered")
                }
                if let error = model.issue {
                    Section("Last error") { Text(error.message).font(.footnote) }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                } footer: {
                    Text("Flight data from United and American, with live positions from adsb.lol, via your Skyline Worker.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Disconnect from the Worker?", isPresented: $isConfirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { model.disconnect() }
            } message: {
                Text("Skyline forgets the URL and token. Flights stay on the Worker.")
            }
        }
    }

    private var connectSection: some View {
        Section {
            TextField("skyline.example.workers.dev", text: $urlString)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("API token", text: $token)
            Button {
                Task { await save() }
            } label: {
                HStack {
                    Text("Connect")
                    if isSaving { Spacer(); ProgressView() }
                }
            }
            .disabled(urlString.nilIfBlank == nil || token.nilIfBlank == nil || isSaving)
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } header: {
            Text("Worker")
        } footer: {
            Text("The token is SKYLINE_API_TOKEN from the Worker's secrets. Skyline stores it in the Keychain.")
        }
    }

    private var alertsLabel: String {
        switch model.notificationsAllowed {
        case true: "Allowed"
        case false: "Off in Settings"
        case nil: "Not asked"
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        issue = await model.saveServer(urlString: urlString, token: token)?.message
        if issue == nil { token = "" }
    }
}
