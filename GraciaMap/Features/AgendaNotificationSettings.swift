import SwiftUI
import UIKit

#if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
@MainActor
struct AgendaNotificationSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let catalog: AgendaCatalog
    @Bindable var state: AgendaState
    let scheduler: LocalNotificationScheduler
    let gate: AgendaNotificationReconcileGate
    let now: Date

    var body: some View {
        NavigationStack {
            Form {
                Section("Permission") {
                    LabeledContent("Notifications", value: permissionTitle)
                        .accessibilityIdentifier("agenda.notifications.permission")
                    if let permission = state.notificationReport?.permission {
                        LabeledContent("Alerts", value: permission.alertsEnabled ? "On" : "Off")
                        LabeledContent("Sounds", value: permission.soundsEnabled ? "On" : "Off")
                    }
                    if state.notificationReport?.permission.authorization == .denied,
                       let settings = URL(string: UIApplication.openSettingsURLString) {
                        Text("Notifications are off for this app.")
                        Button("Open Settings") { openURL(settings) }
                            .accessibilityIdentifier("agenda.notifications.openSettings")
                    }
                }

                Section {
                    Toggle(
                        "Favorite event reminders",
                        isOn: Binding(
                            get: { state.favoriteRemindersEnabled },
                            set: { value in update(.favoriteReminders, enabled: value) }
                        )
                    )
                    .accessibilityIdentifier("agenda.notifications.favorites")
                    .accessibilityLabel("Favorite event reminders. Reminds you 30 minutes before each favorite starts, on this iPhone.")
                    if let report = state.notificationReport {
                        LabeledContent(
                            "Scheduled",
                            value: report.favoriteCount == 1 ? "1 event" : "\(report.favoriteCount) events"
                        )
                            .accessibilityIdentifier("agenda.notifications.favoriteScheduled")
                    }
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-agenda-notification-fixture") {
                        Text("Fixture permission requests: \(AgendaNotificationDebug.requestCount)")
                            .accessibilityIdentifier("agenda.notifications.fixtureRequests")
                        if let report = state.notificationReport {
                            Text("Fixture readback: favorites \(report.favoriteCount), daily \(report.dailyCount)")
                                .accessibilityIdentifier("agenda.notifications.fixtureReadback")
                        }
                    }
                    #endif
                } footer: {
                    Text("Reminds you 30 minutes before each favorite starts, on this iPhone.")
                        .accessibilityIdentifier("agenda.notifications.favoritesCopy")
                }

                Section {
                    Toggle(
                        "Daily agenda at 09:00",
                        isOn: Binding(
                            get: { state.dailyAgendaEnabled },
                            set: { value in update(.dailyAgenda, enabled: value) }
                        )
                    )
                    .accessibilityIdentifier("agenda.notifications.daily")
                    if let report = state.notificationReport {
                        LabeledContent(
                            "Scheduled",
                            value: report.dailyCount == 1 ? "1 day" : "\(report.dailyCount) days"
                        )
                        .accessibilityIdentifier("agenda.notifications.dailyScheduled")
                        if !report.dailyDays.isEmpty {
                            Text(report.dailyDays.prefix(8).joined(separator: " · "))
                                .font(.footnote.monospacedDigit())
                                .accessibilityLabel("Scheduled Barcelona dates: \(report.dailyDays.joined(separator: ", "))")
                                .accessibilityIdentifier("agenda.notifications.dailyDates")
                        }
                    }
                } footer: {
                    Text("A morning summary at 09:00 (Barcelona time) for each remaining festival day where you have favorites. Days without favorites—or with only events already ended by 09:00—get no summary.")
                }

                if let report = state.notificationReport, report.cappedCount > 0 {
                    Section("Notification limit") {
                        Text("Your nearest 48 agenda notifications are scheduled. Later dates will be queued the next time you open the app — they are not added automatically as dates pass.")
                    }
                }

                Section("Delivery and freshness") {
                    Text("Ordinary notifications may be delayed or suppressed by Focus, Scheduled Summary, device state, or notification settings. The app cannot promise a banner, sound, or exact visible-alert time.")
                    Text("Daily agendas are prepared in advance for 09:00 (Barcelona time). If the programme changes after scheduling, a notification may be out of date until you next open the app, when it will be refreshed.")
                }
            }
            .accessibilityIdentifier("agenda.notifications.form")
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                await state.reconcileNotifications(
                    catalog: catalog,
                    scheduler: scheduler,
                    gate: gate,
                    now: now
                )
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var permissionTitle: String {
        switch state.notificationReport?.permission.authorization {
        case .authorized: "Allowed"
        case .provisional: "Provisional"
        case .ephemeral: "Temporary"
        case .denied: "Denied"
        case .notDetermined: "Not requested"
        case nil: "Checking…"
        }
    }

    private func update(_ preference: AgendaNotificationPreference, enabled: Bool) {
        let generation = state.beginNotificationPreferenceIntent(preference, enabled: enabled)
        Task {
            await state.completeNotificationPreferenceIntent(
                preference,
                enabled: enabled,
                generation: generation,
                catalog: catalog,
                scheduler: scheduler,
                gate: gate,
                now: now
            )
        }
    }
}
#endif
