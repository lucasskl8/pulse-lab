import SwiftUI
import StrandDesign
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// "Export to AI": packs the same data summary the Coach sends to a provider (daily scores, sleep,
/// HRV, resting HR, recent workouts) behind a short coaching brief, so it can be pasted into any AI
/// chat app the wearer already uses, free tiers included. No key, no network call from this app: the
/// text only leaves the phone through the system share sheet or clipboard, when the wearer chooses
/// (Pulse Lab).
struct ExportToAICard: View {
    @EnvironmentObject var coach: AICoachEngine
    @State private var text: String?
    @State private var copied = false

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Export to AI").strandOverline()
                Text("Send your last weeks of data to ChatGPT, Claude, Gemini or any AI chat, and ask it anything. No API key needed.")
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let text {
                    HStack(spacing: 10) {
                        ShareLink(item: text) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(StrandFont.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StrandPalette.accent)
                        Button {
                            copyToClipboard(text)
                            copied = true
                        } label: {
                            Group {
                                if copied {
                                    Label("Copied", systemImage: "checkmark")
                                } else {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                            }
                            .font(StrandFont.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(StrandPalette.accent)
                    }
                    Text("About \(max(1, text.count / 4)) tokens. It contains your health numbers, so only send it to an app you trust.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { text = await Self.build(coach: coach) }
    }

    /// The pasted text: a brief that tells the receiving model how to read the data, then the data.
    static func build(coach: AICoachEngine) async -> String {
        let context = await coach.buildFullContext()
        return """
        I track my body with a WHOOP strap read by the Pulse Lab app. Below is a summary of my own data. \
        Please act as my coach.

        How to read it:
        \(AICoachEngine.defaultSystemPrompt)

        --- MY DATA ---
        \(context)
        --- END OF DATA ---

        Start with a short read of how I'm doing this week and a concrete plan for today. Then answer my questions.
        """
    }

    private func copyToClipboard(_ s: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = s
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}
