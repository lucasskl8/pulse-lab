import SwiftUI
import StrandDesign

/// Walks through putting a WHOOP 5.0 / MG into pairing mode, one instruction at a time, because both
/// hands are on the band while it is followed.
struct PairingModeGuide: View {
    /// Called once the wearer says the light flashes blue.
    let onReady: () -> Void
    @State private var step: Int

    private let steps = WhoopModel.whoop5mg.pairingModeSteps

    init(startAt step: Int = 0, onReady: @escaping () -> Void) {
        _step = State(initialValue: step)
        self.onReady = onReady
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule().fill(i <= step ? StrandPalette.accent : StrandPalette.hairlineStrong).frame(width: 24, height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Step \(step + 1) of \(steps.count)"))

            PairingBand(light: [.none, .green, .blue][step], tapping: step == 2)

            Text(verbatim: steps[step])
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 66, alignment: .top)

            if step < steps.count - 1 {
                Button { step += 1 } label: { Text("Next") }.buttonStyle(NoopPrimaryButtonStyle())
            } else {
                Button(action: onReady) { Text("It's flashing blue") }.buttonStyle(NoopPrimaryButtonStyle())
            }
            // Always laid out, so the main button stays put between steps.
            Button { step -= 1 } label: { Text("Back").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary) }
                .buttonStyle(.plain)
                .opacity(step > 0 ? 1 : 0)
                .disabled(step == 0)
                .accessibilityHidden(step == 0)
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }
}

/// A simple outline of the band with its light, and a ring where to tap.
private struct PairingBand: View {
    enum Light { case none, green, blue }
    let light: Light
    let tapping: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let beat = motion.poseStill(reduceMotion) || Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(StrandPalette.textTertiary, lineWidth: 2)
                    .frame(width: 60, height: 146)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(StrandPalette.surfaceInset)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(StrandPalette.textTertiary, lineWidth: 2))
                    .frame(width: 50, height: 52)
                if light != .none {
                    Circle().fill(color).frame(width: 13, height: 13)
                        .shadow(color: color, radius: beat ? 8 : 0)
                        .opacity(beat ? 1 : 0.15)
                }
                if tapping {
                    Circle().strokeBorder(StrandPalette.textPrimary.opacity(beat ? 0.7 : 0.2), lineWidth: 2)
                        .frame(width: 36, height: 36)
                        .scaleEffect(beat ? 1 : 1.35)
                        .animation(motion.poseStill(reduceMotion) ? nil : .easeOut(duration: 0.4), value: beat)
                }
            }
        }
        .frame(height: 156)
        .accessibilityHidden(true)
    }

    private var color: Color { light == .green ? StrandPalette.statusPositive : StrandPalette.metricCyan }
}
