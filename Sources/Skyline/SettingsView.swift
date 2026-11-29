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
            ScrollView {
                VStack(spacing: 14) {
                    workerCard
                    pushCard
                    if let error = model.issue {
                        VStack(alignment: .leading, spacing: 6) {
                            CockpitSectionHeader(title: "Last Error")
                            Text(error.message)
                                .font(.footnote)
                                .foregroundStyle(CockpitTheme.amber)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
                        }
                    }
                    HStack {
                        Text("Version")
                            .font(.system(size: 13))
                            .foregroundStyle(CockpitTheme.muted)
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CockpitTheme.ink)
                    }
                    .padding(12)
                    .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
                }
                .padding(16)
            }
            .background(CockpitTheme.canvas.ignoresSafeArea())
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
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var workerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionHeader(title: "Worker")
            VStack(spacing: 10) {
                switch model.connection {
                case .demo:
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").foregroundStyle(CockpitTheme.accent)
                        Text("Demo mode · relaunch without -demo to connect.")
                            .font(.footnote)
                            .foregroundStyle(CockpitTheme.muted)
                        Spacer()
                    }
                case .configured(let config):
                    row("Host", value: config.baseURL.host() ?? config.baseURL.absoluteString, mono: true)
                    row("Token", value: String(repeating: "•", count: 8) + config.token.suffix(4), mono: true)
                    if let fetchedAt = model.fetchedAt {
                        HStack {
                            Text("Last sync").font(.system(size: 13)).foregroundStyle(CockpitTheme.muted)
                            Spacer()
                            Text(fetchedAt, style: .relative)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(CockpitTheme.green)
                        }
                    }
                    Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                    Button("Disconnect", role: .destructive) { isConfirmingDisconnect = true }
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .unconfigured:
                    TextField("skyline.example.workers.dev", text: $urlString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    SecureField("API token", text: $token)
                        .padding(10)
                        .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSaving { ProgressView().tint(CockpitTheme.canvas) }
                            else { Text("Connect").font(.system(size: 14, weight: .bold)) }
                            Spacer()
                        }
                        .foregroundStyle(CockpitTheme.canvas)
                        .padding(.vertical, 10)
                        .background(urlString.nilIfBlank == nil || token.nilIfBlank == nil || isSaving ? CockpitTheme.dim : CockpitTheme.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(urlString.nilIfBlank == nil || token.nilIfBlank == nil || isSaving)
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(CockpitTheme.amber)
                    }
                }
            }
            .padding(12)
            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
        }
    }

    private var pushCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionHeader(title: "Push")
            VStack(spacing: 10) {
                row("Alerts", value: alertsLabel, tint: model.notificationsAllowed == true ? CockpitTheme.green : CockpitTheme.ink)
                row("APNs Token", value: model.deviceRegistered ? "Registered" : "Not registered", tint: model.deviceRegistered ? CockpitTheme.green : CockpitTheme.muted)
            }
            .padding(12)
            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
        }
    }

    private func row(_ label: String, value: String, mono: Bool = false, tint: Color = CockpitTheme.ink) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(CockpitTheme.muted)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: mono ? .monospaced : .default))
                .foregroundStyle(tint)
                .lineLimit(1)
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
