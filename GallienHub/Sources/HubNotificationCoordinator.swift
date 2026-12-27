import BackgroundTasks
import Combine
import Foundation
import UIKit
import UserNotifications

private struct HubEventEnvelope: Decodable {
    let events: [HubNotificationEvent]
}

private struct HubNotificationEvent: Decodable {
    let id: Int
    let source: String
    let severity: String
    let title: String
    let detail: String
    let state: String
    let firstSeen: Int
    let openedAt: Int?

    enum CodingKeys: String, CodingKey {
        case id, source, severity, title, detail, state
        case firstSeen = "first_seen"
        case openedAt = "opened_at"
    }

    var notificationKey: String {
        "\(id)-\(openedAt ?? firstSeen)"
    }
}

@MainActor
final class HubNotificationCoordinator: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = HubNotificationCoordinator()
    /// Warnungen kommen über ntfy aufs Handy — dann keine eigenen Mitteilungen.
    static let ueberNtfyKey = "gallienHub.mitteilungenUeberNtfy"

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    var openControlHandler: (() -> Void)?

    private let notificationCenter = UNUserNotificationCenter.current()
    private let refreshIdentifier = "com.gallien.hub.refresh"
    private let notificationHistoryKey = "gallienHub.notificationHistory"
    private var isConfigured = false

    private override init() {
        super.init()
    }

    func configure() {
        guard !isConfigured else { return }
        isConfigured = true
        notificationCenter.delegate = self

        let openAction = UNNotificationAction(
            identifier: "OPEN_CONTROL",
            title: "Zentrale öffnen",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: "GALLIEN_SERVER_EVENT",
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        notificationCenter.setNotificationCategories([category])

        // Auf der Hauptwarteschlange, damit der Koordinator (MainActor) die
        // Aufgabe direkt übernehmen kann.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: refreshIdentifier,
            using: .main
        ) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let refreshTask = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.handle(refreshTask)
            }
        }
    }

    func requestAuthorizationIfNeeded() {
        Task {
            _ = await notificationsAreAllowed(requestIfNeeded: true)
        }
    }

    func scheduleBackgroundRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: refreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    @discardableResult
    func refreshFromServer() async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            let data = try await NetzTransport().senden("GET", "/api/control/events", body: nil, csrf: nil)
            guard !Task.isCancelled else { return false }
            let envelope = try JSONDecoder().decode(HubEventEnvelope.self, from: data)
            await publishNotifications(for: envelope.events)
            return true
        } catch {
            return false
        }
    }

    private func handle(_ task: BGAppRefreshTask) {
        scheduleBackgroundRefresh()
        // BGTask ist nicht Sendable, wird aber nur hier auf dem MainActor benutzt.
        nonisolated(unsafe) let aufgabe = task
        let operation = Task { [weak self] in
            guard let self else {
                aufgabe.setTaskCompleted(success: false)
                return
            }
            let success = await self.refreshFromServer()
            aufgabe.setTaskCompleted(success: success)
        }
        task.expirationHandler = {
            operation.cancel()
        }
    }

    private func notificationsAreAllowed(requestIfNeeded: Bool) async -> Bool {
        var settings = await notificationCenter.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        if settings.authorizationStatus == .notDetermined,
           requestIfNeeded,
           UIApplication.shared.applicationState == .active {
            _ = try? await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
            settings = await notificationCenter.notificationSettings()
            authorizationStatus = settings.authorizationStatus
        }
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    private func publishNotifications(for events: [HubNotificationEvent]) async {
        guard !UserDefaults.standard.bool(forKey: Self.ueberNtfyKey) else { return }
        guard await notificationsAreAllowed(requestIfNeeded: true) else { return }

        var history = UserDefaults.standard.dictionary(forKey: notificationHistoryKey) as? [String: Double] ?? [:]
        let candidates = events
            .filter { $0.state == "open" && ($0.severity == "critical" || $0.severity == "warning") }
            .sorted { left, right in
                if left.severity == right.severity { return left.id > right.id }
                return left.severity == "critical"
            }
            .filter { history[$0.notificationKey] == nil }
            .prefix(4)

        for event in candidates {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.subtitle = event.severity == "critical" ? "Kritischer Serverhinweis" : "Serverhinweis"
            content.body = event.detail
            content.sound = .default
            content.threadIdentifier = event.source
            content.categoryIdentifier = "GALLIEN_SERVER_EVENT"
            content.userInfo = ["view": "control"]

            let request = UNNotificationRequest(
                identifier: "gallien-event-\(event.notificationKey)",
                content: content,
                trigger: nil
            )
            do {
                try await notificationCenter.add(request)
                history[event.notificationKey] = Date().timeIntervalSince1970
            } catch {
                continue
            }
        }

        if history.count > 100 {
            history = Dictionary(
                uniqueKeysWithValues: history
                    .sorted { $0.value > $1.value }
                    .prefix(100)
                    .map { ($0.key, $0.value) }
            )
        }
        UserDefaults.standard.set(history, forKey: notificationHistoryKey)
        abgleichen(offen: Set(events.filter { $0.state == "open" && $0.severity != "info" }.map(\.notificationKey)))
    }

    /// Abzeichen und alte Mitteilungen an den Stand des Servers anpassen:
    /// Was erledigt ist, verschwindet. `offen` enthält „id-geöffnet“ je Warnung.
    func abgleichen(offen: Set<String>) {
        let ueberNtfy = UserDefaults.standard.bool(forKey: Self.ueberNtfyKey)
        notificationCenter.setBadgeCount(ueberNtfy ? 0 : min(offen.count, 99), withCompletionHandler: nil)
        Self.raeumeAuf(offen: offen)
    }

    private nonisolated static func raeumeAuf(offen: Set<String>) {
        let zentrale = UNUserNotificationCenter.current()
        zentrale.getDeliveredNotifications { mitteilungen in
            let erledigt = mitteilungen.map(\.request.identifier).filter { kennung in
                kennung.hasPrefix("gallien-event-") && !offen.contains(String(kennung.dropFirst("gallien-event-".count)))
            }
            guard !erledigt.isEmpty else { return }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: erledigt)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.content.userInfo["view"] as? String == "control" {
            Task { @MainActor [weak self] in
                self?.openControlHandler?()
            }
        }
        completionHandler()
    }
}
