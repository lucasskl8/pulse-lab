#if canImport(AlarmKit)
import AlarmKit

/// Shared by the app, which schedules the phone alarm, and the widget extension, which draws its snooze.
@available(iOS 26.0, *)
struct PulseLabAlarmMetadata: AlarmMetadata {}
#endif
