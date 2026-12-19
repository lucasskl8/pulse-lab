import SwiftUI
import StrandDesign

/// Sheet behind the "Send to Strava" button: one-time setup with the wearer's own Strava API app, then
/// the upload itself (Pulse Lab). `makeTcx` builds the file only when the wearer taps Send.
struct StravaSendSheet: View {
    let workoutName: String
    let fileName: String
    let makeTcx: () async -> Data

    @ObservedObject private var strava = StravaUploader.shared
    @Environment(\.dismiss) private var dismiss
    @State private var clientIdDraft = ""
    @State private var secretDraft = ""
    @State private var busy = false
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Strava only lets apps upload for accounts with a paid Strava subscription. Without one, use Share for Strava and upload the file on strava.com for free.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                if !strava.isConnected {
                    Section {
                        Text("1. Open strava.com/settings/api and create an app. Set Authorization Callback Domain to localhost.\n2. Paste its Client ID and Client Secret here, then tap Connect.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        TextField("Client ID", text: $clientIdDraft)
                            .keyboardType(.numberPad)
                        SecureField("Client Secret", text: $secretDraft)
                        Button("Connect Strava") {
                            strava.saveCredentials(clientId: clientIdDraft, clientSecret: secretDraft)
                            run { try await strava.connect() }
                        }
                        .disabled(busy || clientIdDraft.isEmpty || (secretDraft.isEmpty && !strava.hasCredentials))
                    }
                } else {
                    Section {
                        Button("Send this workout") {
                            run {
                                let data = await makeTcx()
                                try await strava.upload(tcx: data, fileName: fileName, name: workoutName)
                                status = String(localized: "Sent. Strava is processing it and it will appear in your feed shortly.")
                            }
                        }
                        .disabled(busy)
                        Button("Disconnect Strava", role: .destructive) { strava.disconnect() }
                    }
                }
                if busy { ProgressView() }
                if let status {
                    Text(verbatim: status)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
            }
            .navigationTitle("Send to Strava")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { clientIdDraft = strava.clientId }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        status = nil
        Task {
            do { try await work() } catch { status = error.localizedDescription }
            busy = false
        }
    }
}
