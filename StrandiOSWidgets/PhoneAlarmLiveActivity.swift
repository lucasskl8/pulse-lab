#if canImport(AlarmKit)
import ActivityKit
import AlarmKit
import StrandDesign
import SwiftUI
import WidgetKit

/// The countdown shown while the phone alarm is snoozed. iOS draws the ringing alarm itself, but an app
/// with a snooze has to supply this, or the system may drop the alarm.
@available(iOS 26.0, *)
struct PhoneAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<PulseLabAlarmMetadata>.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "alarm.fill").font(.title2).foregroundStyle(StrandPalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Alarm snoozed").font(.caption).foregroundStyle(StrandPalette.textSecondary)
                    remaining(context.state).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(StrandPalette.textPrimary)
                }
                Spacer()
            }
            .padding()
            .activityBackgroundTint(StrandPalette.surfaceBase)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "alarm.fill").foregroundStyle(StrandPalette.accent) }
                DynamicIslandExpandedRegion(.center) { Text(verbatim: "Alarm snoozed").font(.caption) }
                DynamicIslandExpandedRegion(.trailing) { remaining(context.state).frame(maxWidth: 60) }
            } compactLeading: {
                Image(systemName: "alarm.fill").foregroundStyle(StrandPalette.accent)
            } compactTrailing: {
                remaining(context.state).frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "alarm.fill").foregroundStyle(StrandPalette.accent)
            }
        }
    }

    @ViewBuilder private func remaining(_ state: AlarmPresentationState) -> some View {
        if case .countdown(let countdown) = state.mode, countdown.fireDate > Date() {
            Text(timerInterval: Date()...countdown.fireDate, countsDown: true).monospacedDigit()
        } else {
            Image(systemName: "bell.fill")
        }
    }
}
#endif
