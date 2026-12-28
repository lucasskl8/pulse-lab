import SwiftUI
import StrandDesign

/// Whether the strap is really sending. The Bluetooth link alone doesn't prove that, so this goes by the
/// last data received. Today, Lab and the strap sheet all read this one answer.
struct PLStrapStatus {
    enum Kind { case receiving, quiet, off }

    /// A link with nothing received for this long counts as quiet.
    static let quietAfter = 60

    let kind: Kind
    /// Unix time of the newest data from the strap, or nil when none was ever stored.
    let lastData: Int?
    let now: Int

    /// - Parameters:
    ///   - hasHeartRate: a live reading is showing. `LiveState` clears it after ten seconds of silence.
    ///   - lastFrame: when the strap last sent anything over this connection.
    ///   - stored: the newest heart rate sample saved from the strap.
    init(connected: Bool, hasHeartRate: Bool, lastFrame: Int?, stored: Int?, now: Int) {
        self.now = now
        if connected, hasHeartRate {
            kind = .receiving
            lastData = now
        } else {
            lastData = [lastFrame, stored].compactMap { $0 }.max()
            let fresh = lastFrame.map { now - $0 < Self.quietAfter } ?? false
            kind = !connected ? .off : fresh ? .receiving : .quiet
        }
    }

    var title: String {
        switch kind {
        case .receiving: return "Strap connected"
        case .quiet: return "Strap connected, but quiet"
        case .off: return "Strap not connected"
        }
    }

    var short: String {
        switch kind {
        case .receiving: return "Connected"
        case .quiet: return "Quiet"
        case .off: return "Not connected"
        }
    }

    var color: Color {
        switch kind {
        case .receiving: return PL.mint
        case .quiet: return PL.warn
        case .off: return PL.bad
        }
    }

    @MainActor var detail: String {
        guard kind != .receiving else { return "Data is coming in now" }
        return lastData.map { "Last data \(Self.when($0, now: now))" } ?? "No data yet"
    }

    @MainActor static func when(_ ts: Int, now: Int) -> String {
        let age = now - ts
        if age < 60 { return "just now" }
        if age < 3600 { return "\(age / 60) min ago" }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        if Calendar.current.isDateInToday(date) { return "today at \(PLFormat.time(ts))" }
        if Calendar.current.isDateInYesterday(date) { return "yesterday at \(PLFormat.time(ts))" }
        return "\(PLFormat.date(date, "d MMM")) at \(PLFormat.time(ts))"
    }
}

/// Hands its content the current strap status, checked again every five seconds.
struct PLStrapReader<Content: View>: View {
    @ViewBuilder let content: (PLStrapStatus) -> Content
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var repo: Repository
    @State private var stored: Int?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            content(PLStrapStatus(connected: live.connected, hasHeartRate: live.heartRate != nil,
                                  lastFrame: live.lastFrameAtUnix, stored: stored, now: Int(Date().timeIntervalSince1970)))
        }
        .task(id: "\(live.connected)-\(repo.refreshSeq)") { stored = await repo.latestHeartRateTs() }
    }
}

/// Today's strap line: always there, so a strap that stopped sending is noticed. Shows the live heart
/// rate while one is coming in.
struct PLStrapRow: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: PLState

    var body: some View {
        PLStrapReader { status in
            Button { state.sheet = .strap } label: {
                HStack(spacing: 10) {
                    Circle().fill(status.color).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: status.title).font(PL.font(14.5, .bold)).foregroundStyle(PL.ink)
                        Text(verbatim: detail(status)).font(PL.font(12.5)).foregroundStyle(PL.mute)
                    }
                    Spacer(minLength: 6)
                    if status.kind == .receiving, let bpm = live.heartRate {
                        PLPulseDot()
                        (Text(verbatim: "\(bpm)").font(PL.font(19, .bold)).foregroundStyle(PL.ink)
                            + Text(verbatim: " bpm").font(PL.font(12.5)).foregroundStyle(PL.mute))
                    }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(PL.mute)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 10).padding(.horizontal, 15)
                .plSurface()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(_ status: PLStrapStatus) -> String {
        guard live.connected, let battery = live.batteryPct else { return status.detail }
        return "\(status.detail) · battery \(Int(battery))%"
    }
}

/// Is the strap connected, when did it last send, and one button to fix it.
struct PLStrapSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: PLState
    @State private var searching = false
    @State private var notFound = false
    @State private var showsPairing = Self.demoStep > 0
    @AppStorage("selectedWhoopModel") private var model: WhoopModel = .whoop4

    var body: some View {
        PLSheetPage(title: "Strap") {
            PLStrapReader { status in
                VStack(alignment: .leading, spacing: 10) {
                    PLInset {
                        HStack(spacing: 11) {
                            Circle().fill(status.color).frame(width: 12, height: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: status.title).font(PL.font(17, .bold)).foregroundStyle(PL.ink)
                                Text(verbatim: status.detail).plSmall()
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    PLInset {
                        VStack(spacing: 10) {
                            line("Heart rate now", live.connected ? live.heartRate.map { "\($0) bpm" } ?? "–" : "–")
                            line("Battery", live.connected ? live.batteryPct.map { "\(Int($0))%" } ?? "–" : "–")
                            line("Last full sync", live.backfilling ? "Syncing now" : live.lastSyncedAt.map { PLStrapStatus.when(Int($0), now: status.now) } ?? "–")
                        }
                    }
                    if let help = help(status) { Text(verbatim: help).plSmall() }
                    action
                    if status.kind == .off, !model.pairingModeSteps.isEmpty { pairing }
                }
            }
            Button { state.sheet = .route(.devices) } label: { Text(verbatim: "Pair or change strap") }.buttonStyle(.plGhost)
        }
        .onChange(of: live.connected) { _, connected in if connected { searching = false; notFound = false } }
        .task(id: searching) {
            guard searching else { return }
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            searching = false
            notFound = !live.connected
            if notFound { withAnimation { showsPairing = true } }
        }
    }

    /// Pairing mode is only needed when reconnecting fails, so the steps stay folded until then.
    private var pairing: some View {
        PLInset {
            DisclosureGroup(isExpanded: $showsPairing) {
                VStack(spacing: 12) {
                    Text(verbatim: "Close the WHOOP app first, then follow these steps.").plSmall()
                    PairingModeGuide(startAt: Self.demoStep) { reconnect() }
                }
                .padding(.top, 12)
            } label: {
                Text(verbatim: "Won't connect? Use pairing mode").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
            }
            .tint(PL.mute)
        }
    }

    /// `--pl-open pairing` shows the last step, for simulator screenshots.
    private static var demoStep: Int {
        #if DEBUG
        return CommandLine.arguments.contains("pairing") ? 2 : 0
        #else
        return 0
        #endif
    }

    private func reconnect() {
        notFound = false
        searching = true
        app.scan()
    }

    @ViewBuilder private var action: some View {
        if live.connected {
            Button { app.ble.syncNow() } label: { Text(verbatim: live.backfilling ? "Syncing…" : "Sync now") }
                .buttonStyle(.plMint)
                .disabled(live.backfilling || !live.historyReady)
        } else if live.activeIsWhoop {
            Button { reconnect() } label: { Text(verbatim: searching ? "Looking for your strap…" : "Reconnect") }
                .buttonStyle(.plMint)
                .disabled(searching)
        }
    }

    private func help(_ status: PLStrapStatus) -> String? {
        switch status.kind {
        case .receiving: return nil
        case .quiet: return live.worn ? "The link is up but nothing is arriving. Check that the strap sits snugly on your wrist."
                                      : "The strap says it is off your wrist. Put it on to get your heart rate."
        case .off:
            if let known = live.reconnectGuide ?? live.pairingHint ?? live.lastSyncError { return known }
            return notFound ? "Not found yet. Charge the strap, keep it next to the phone, close the WHOOP app, then try again."
                            : "Keep the strap near your phone, with Bluetooth on. It saves your data and sends it once connected."
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: title).font(PL.font(15)).foregroundStyle(PL.ink)
            Spacer()
            Text(verbatim: value).font(PL.font(15, .semibold)).foregroundStyle(PL.note)
        }
    }
}
