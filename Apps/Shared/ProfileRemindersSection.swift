import BoardifyCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// „Erinnerungen“ in the profile surface: the daily digest of this device, its time, and what
/// to do when notifications are not allowed.
struct ProfileRemindersSection: View {
    @Bindable var controller: DailyDigestController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Einmal am Tag eine Mitteilung mit der Zahl der fälligen und überfälligen Aufgaben, ohne Aufgabentitel. Gilt nur für dieses Gerät.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            Toggle(isOn: $controller.isEnabled) {
                // Wraps instead of truncating at the accessibility sizes.
                Text("Tägliche Übersicht")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .boardifySheetRow()
            DatePicker("Uhrzeit", selection: $controller.time, displayedComponents: .hourAndMinute)
                .disabled(controller.isEnabled == false)
                .boardifySheetRow()
            ReminderPermissionStatus(permission: controller.permission)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .task {
            await controller.refreshPermission()
        }
    }
}

/// Explains the permission in words; the state is never shown by color alone.
struct ReminderPermissionStatus: View {
    let permission: NotificationPermission

    @Environment(\.openURL) private var openURL

    var body: some View {
        switch permission {
        case .notDetermined:
            Text("Starboard fragt nach der Erlaubnis für Mitteilungen, sobald du zum ersten Mal ein Fälligkeitsdatum setzt.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case .denied:
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text("Mitteilungen für Starboard sind ausgeschaltet. Erlaube sie in den Einstellungen, damit die Übersicht ankommt.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "bell.slash")
                        .accessibilityHidden(true)
                }
                .font(.footnote)
                .foregroundStyle(.boardifyInk)
                if let settingsURL = Self.notificationSettingsURL {
                    Button {
                        openURL(settingsURL)
                    } label: {
                        Text("Einstellungen öffnen")
                            .font(.body.weight(.medium))
                            #if os(iOS)
                            .frame(minHeight: 44, alignment: .leading)
                            #endif
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .tint(.boardifyInk)
                }
            }
        case .allowed:
            EmptyView()
        }
    }

    private static var notificationSettingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openNotificationSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #endif
    }
}

#if DEBUG
@MainActor
private final class PreviewDigestCenter: DailyDigestNotificationCenter {
    let permission: NotificationPermission

    init(permission: NotificationPermission) {
        self.permission = permission
    }

    func currentPermission() async -> NotificationPermission { permission }
    func requestPermission() async -> NotificationPermission { permission }
    func pendingDigestIdentifiers() async -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func schedule(_ entries: [DailyDigestEntry]) async throws {}
}

/// A local profile without Apple session, for the preview only.
@MainActor
private final class PreviewGateSource: IntegrationGateSource {
    private let session: ProfileSession
    let selection = ProfileSelection.local
    let hasStoredAppleSession = false
    let hasSettledFirstCheck = true
    let identityState = AppleProfileGateState.local

    init(session: ProfileSession) {
        self.session = session
    }

    var activeScope: WorkspaceScope? {
        session.activeScope
    }
}

@MainActor
private func previewController(permission: NotificationPermission) -> DailyDigestController? {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ReminderPreview-\(UUID().uuidString)")
    guard let session = try? ProfileSession(rootDirectory: root) else { return nil }
    let store = MemoryDailyDigestSettingsStore()
    let center = PreviewDigestCenter(permission: permission)
    let scheduler = DailyDigestScheduler(
        session: session,
        gate: IntegrationWorkspaceGate(source: PreviewGateSource(session: session), timeout: .zero),
        settings: store,
        center: center
    )
    return DailyDigestController(store: store, scheduler: scheduler, center: center)
}

#Preview("Erinnerungen – noch nicht gefragt") {
    if let controller = previewController(permission: .notDetermined) {
        ProfileRemindersSection(controller: controller)
            .padding()
    }
}

#Preview("Erinnerungen – ausgeschaltet") {
    if let controller = previewController(permission: .denied) {
        ProfileRemindersSection(controller: controller)
            .padding()
    }
}
#endif
