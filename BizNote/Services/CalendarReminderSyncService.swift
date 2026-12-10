import EventKit
import Foundation
import SwiftData

@MainActor
final class CalendarReminderSyncService {
    static let shared = CalendarReminderSyncService()
    nonisolated static let workLogCalendarSyncKey = "integration.syncWorkLogEventsWithCalendar"

    struct Destination: Identifiable, Equatable {
        let id: String
        let title: String
        let sourceTitle: String
    }

    private let eventStore = EKEventStore()
    private let defaults = UserDefaults.standard
    private let calendarIdentifierKey = "integration.selectedEventCalendarIdentifier"
    private let reminderListIdentifierKey = "integration.selectedReminderListIdentifier"
    private var workLogReminderIDs: [UUID: String] = [:]
    private var workLogReminderQueue: Task<Void, Never>?

    private init() {}

    func eventCalendars(requestAccess: Bool) async -> [Destination] {
        guard await hasEventAccess(requestIfNeeded: requestAccess) else { return [] }
        return destinations(for: .event)
    }

    func reminderLists(requestAccess: Bool) async -> [Destination] {
        guard await hasReminderAccess(requestIfNeeded: requestAccess) else { return [] }
        return destinations(for: .reminder)
    }

    func syncEvent(for preset: ExhibitionPreset) async {
        guard defaults.bool(forKey: "integration.syncEventsWithCalendar"),
              await hasEventAccess(requestIfNeeded: true),
              let calendar = selectedCalendar(for: .event, identifierKey: calendarIdentifierKey) else { return }

        let event = preset.calendarEventIdentifier
            .flatMap { eventStore.event(withIdentifier: $0) }
            ?? EKEvent(eventStore: eventStore)

        event.calendar = calendar
        event.title = preset.name.isEmpty ? String(localized: "note.untitled") : preset.name
        event.startDate = Calendar.current.startOfDay(for: preset.startDate)
        event.endDate = allDayEndDate(for: preset.endDate)
        event.isAllDay = true
        event.location = preset.venue
        event.notes = eventNotes(for: preset)

        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
            preset.calendarEventIdentifier = event.eventIdentifier
        } catch {
            eventStore.reset()
        }
    }

    func removeEvent(for preset: ExhibitionPreset) async {
        guard let identifier = preset.calendarEventIdentifier,
              await hasEventAccess(requestIfNeeded: false),
              let event = eventStore.event(withIdentifier: identifier) else { return }
        do {
            try eventStore.remove(event, span: .thisEvent, commit: true)
        } catch {
            eventStore.reset()
        }
    }

    func authorizeWorkLogCalendarSync() async -> Bool {
        guard defaults.bool(forKey: Self.workLogCalendarSyncKey) else { return false }
        return await hasEventAccess(requestIfNeeded: true)
    }

    func refreshWorkLogEvents(
        _ entries: [WorkLogTemplateData.MajorEvent],
        in noteID: UUID
    ) -> [WorkLogTemplateData.MajorEvent] {
        guard defaults.bool(forKey: Self.workLogCalendarSyncKey) else { return entries }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            break
        default:
            return entries
        }

        return entries.map { entry in
            guard entry.hasPendingCalendarChanges != true,
                  entry.calendarEventIdentifier != nil || entry.lastSyncedStartDate != nil,
                  let event = findWorkLogEvent(entry, url: workLogEventURL(entry.id, noteID: noteID))
            else { return entry }

            var refreshed = entry
            refreshed.title = event.title ?? ""
            refreshed.startDate = event.startDate
            refreshed.endDate = event.endDate
            refreshed.location = event.location
            refreshed.details = event.notes
            refreshed.calendarEventIdentifier = event.eventIdentifier
            refreshed.lastSyncedStartDate = event.startDate
            return refreshed
        }
    }

    func syncWorkLogEvent(
        _ entry: WorkLogTemplateData.MajorEvent,
        in noteID: UUID
    ) async -> WorkLogTemplateData.MajorEvent? {
        guard defaults.bool(forKey: Self.workLogCalendarSyncKey),
              let start = entry.startDate, let end = entry.endDate, start < end,
              await hasEventAccess(requestIfNeeded: true),
              defaults.bool(forKey: Self.workLogCalendarSyncKey) else { return nil }

        let url = workLogEventURL(entry.id, noteID: noteID)
        let event = findWorkLogEvent(entry, url: url) ?? EKEvent(eventStore: eventStore)
        if event.calendar == nil {
            let selected = defaults.string(forKey: calendarIdentifierKey)
                .flatMap { eventStore.calendar(withIdentifier: $0) }
            guard let calendar = selected?.allowsContentModifications == true
                    ? selected : eventStore.defaultCalendarForNewEvents,
                  calendar.allowsContentModifications else { return nil }
            event.calendar = calendar
        }
        event.title = entry.title
        if let location = entry.location {
            event.location = location.isEmpty ? nil : location
        }
        if let details = entry.details {
            event.notes = details.isEmpty ? nil : details
        }
        event.startDate = start
        event.endDate = end
        event.isAllDay = false
        event.url = url

        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
            var synced = entry
            synced.calendarEventIdentifier = event.eventIdentifier
            synced.lastSyncedStartDate = start
            synced.hasPendingCalendarChanges = nil
            return synced
        } catch {
            return nil
        }
    }

    func removeWorkLogEvent(_ entry: WorkLogTemplateData.MajorEvent, in noteID: UUID) async -> Bool {
        guard defaults.bool(forKey: Self.workLogCalendarSyncKey),
              entry.calendarEventIdentifier != nil || entry.lastSyncedStartDate != nil else { return true }
        guard await hasEventAccess(requestIfNeeded: false) else { return false }
        guard defaults.bool(forKey: Self.workLogCalendarSyncKey) else { return true }
        let url = workLogEventURL(entry.id, noteID: noteID)
        guard let event = findWorkLogEvent(entry, url: url) else { return true }
        do {
            try eventStore.remove(event, span: .thisEvent, commit: true)
            return true
        } catch {
            return false
        }
    }

    private func workLogEventURL(_ entryID: UUID, noteID: UUID) -> URL {
        URL(string: "biznote://work-log/\(noteID.uuidString)/\(entryID.uuidString)")!
    }

    private func findWorkLogEvent(_ entry: WorkLogTemplateData.MajorEvent, url: URL) -> EKEvent? {
        if let identifier = entry.calendarEventIdentifier,
           let event = eventStore.event(withIdentifier: identifier), event.url == url {
            return event
        }
        for start in [entry.lastSyncedStartDate, entry.startDate].compactMap({ $0 }) {
            let day = Calendar.current.startOfDay(for: start)
            guard let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: day) else { continue }
            let predicate = eventStore.predicateForEvents(withStart: day, end: nextDay, calendars: nil)
            if let event = eventStore.events(matching: predicate).first(where: { $0.url == url }) {
                return event
            }
        }
        return nil
    }

    /// Work log tasks that are still open are copied into each new day's log as new items,
    /// so they are matched by task name instead of by item: each task has one reminder, and it
    /// shows the state from the most recent work log. Older logs never overwrite a newer state,
    /// and copies made by older versions of the app are removed.
    func syncWorkLogReminder(
        itemID: UUID,
        task: String,
        statusText: String,
        logDate: Date,
        isCompleted: Bool,
        existingIdentifier: String?
    ) async -> String? {
        let title = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty,
              defaults.bool(forKey: "integration.syncTasksWithReminders"),
              await hasReminderAccess(requestIfNeeded: true),
              let list = selectedCalendar(for: .reminder, identifierKey: reminderListIdentifierKey),
              let url = workLogReminderURL(for: title) else {
            return existingIdentifier
        }

        // Saves from one note can overlap (one per keystroke); run them one at a time so the
        // second one sees the reminder the first one created.
        let previous = workLogReminderQueue
        let current = Task { @MainActor () -> String? in
            await previous?.value
            return await self.applyWorkLogReminder(
                itemID: itemID, title: title, statusText: statusText, logDate: logDate,
                isCompleted: isCompleted, existingIdentifier: existingIdentifier, list: list, url: url
            )
        }
        workLogReminderQueue = Task { _ = await current.value }
        return await current.value
    }

    private func applyWorkLogReminder(
        itemID: UUID,
        title: String,
        statusText: String,
        logDate: Date,
        isCompleted: Bool,
        existingIdentifier: String?,
        list: EKCalendar,
        url: URL
    ) async -> String? {
        let knownIdentifier = workLogReminderIDs[itemID] ?? existingIdentifier
        let existing = knownIdentifier.flatMap { eventStore.calendarItem(withIdentifier: $0) as? EKReminder }
        let matches = await workLogReminderIdentifiers(in: list, url: url)
            .compactMap { eventStore.calendarItem(withIdentifier: $0) as? EKReminder }

        let reminder: EKReminder
        if let newest = matches.max(by: { reminderDueDate($0) < reminderDueDate($1) }) {
            reminder = newest
        } else if let existing, reminderDueDate(existing) <= logDate {
            // The task was renamed, or this is a reminder made before task matching existed.
            reminder = existing
        } else {
            reminder = EKReminder(eventStore: eventStore)
        }

        var duplicates = matches.filter { $0 !== reminder }
        if let existing, existing !== reminder, existing.url == nil || existing.url == url,
           !duplicates.contains(where: { $0 === existing }) {
            duplicates.append(existing)
        }

        let isNew = reminder.calendar == nil
        if isNew || reminderDueDate(reminder) <= logDate {
            reminder.calendar = list
            reminder.title = title
            reminder.notes = statusText
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: logDate
            )
            reminder.isCompleted = isCompleted
            reminder.url = url
        }

        do {
            if reminder.hasChanges {
                try eventStore.save(reminder, commit: false)
            }
            for duplicate in duplicates {
                try eventStore.remove(duplicate, commit: false)
            }
            try eventStore.commit()
            workLogReminderIDs[itemID] = reminder.calendarItemIdentifier
            return reminder.calendarItemIdentifier
        } catch {
            eventStore.reset()
            return existingIdentifier
        }
    }

    private func workLogReminderIdentifiers(in list: EKCalendar, url: URL) async -> [String] {
        let predicate = eventStore.predicateForReminders(in: [list])
        return await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                let identifiers = (reminders ?? [])
                    .filter { $0.url == url }
                    .map(\.calendarItemIdentifier)
                continuation.resume(returning: identifiers)
            }
        }
    }

    private func reminderDueDate(_ reminder: EKReminder) -> Date {
        reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) } ?? .distantPast
    }

    /// Identifies a work log task by its name, ignoring case and extra spaces.
    private func workLogReminderURL(for title: String) -> URL? {
        let key = WorkLogLink.taskKey(title)
        var components = URLComponents()
        components.scheme = "biznote"
        components.host = "work-log"
        components.path = "/task"
        components.queryItems = [URLQueryItem(name: "name", value: key)]
        return components.url
    }

    func syncReminder(
        title: String,
        detail: String,
        assignees: [String],
        dueDate: Date,
        isCompleted: Bool,
        existingIdentifier: String?
    ) async -> String? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              defaults.bool(forKey: "integration.syncTasksWithReminders"),
              await hasReminderAccess(requestIfNeeded: true),
              let list = selectedCalendar(for: .reminder, identifierKey: reminderListIdentifierKey) else {
            return existingIdentifier
        }

        let reminder = existingIdentifier
            .flatMap { eventStore.calendarItem(withIdentifier: $0) as? EKReminder }
            ?? EKReminder(eventStore: eventStore)

        reminder.calendar = list
        reminder.title = trimmedTitle
        reminder.notes = reminderNotes(detail: detail, assignees: assignees)
        reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
        reminder.isCompleted = isCompleted

        do {
            try eventStore.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        } catch {
            eventStore.reset()
            return existingIdentifier
        }
    }

    private func destinations(for entityType: EKEntityType) -> [Destination] {
        let calendars = eventStore.calendars(for: entityType)
            .filter(\.allowsContentModifications)
            .filter { isICloudSource($0.source) }

        return calendars
            .sorted {
                let sourceCompare = $0.source.title.localizedStandardCompare($1.source.title)
                if sourceCompare != .orderedSame { return sourceCompare == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            .map { Destination(id: $0.calendarIdentifier, title: $0.title, sourceTitle: $0.source.title) }
    }

    private func selectedCalendar(for entityType: EKEntityType, identifierKey: String) -> EKCalendar? {
        let selectedIdentifier = defaults.string(forKey: identifierKey) ?? ""
        if !selectedIdentifier.isEmpty,
           let calendar = eventStore.calendar(withIdentifier: selectedIdentifier),
           calendar.allowsContentModifications {
            return calendar
        }

        let calendars = eventStore.calendars(for: entityType)
            .filter(\.allowsContentModifications)
            .filter { isICloudSource($0.source) }

        return calendars.first
    }

    private func hasEventAccess(requestIfNeeded: Bool) async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            return true
        case .notDetermined where requestIfNeeded:
            return await withCheckedContinuation { continuation in
                eventStore.requestFullAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func hasReminderAccess(requestIfNeeded: Bool) async -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized:
            return true
        case .notDetermined where requestIfNeeded:
            return await withCheckedContinuation { continuation in
                eventStore.requestFullAccessToReminders { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func isICloudSource(_ source: EKSource) -> Bool {
        source.sourceType == .calDAV && source.title.localizedCaseInsensitiveContains("iCloud")
    }

    private func allDayEndDate(for endDate: Date) -> Date {
        let startOfEndDate = Calendar.current.startOfDay(for: endDate)
        return Calendar.current.date(byAdding: .day, value: 1, to: startOfEndDate) ?? startOfEndDate
    }

    private func eventNotes(for preset: ExhibitionPreset) -> String {
        [
            preset.introduction.isEmpty ? nil : "\(String(localized: "exhibitions.introduction", defaultValue: "Event Introduction")): \(preset.introduction)",
            preset.exhibitItems.isEmpty ? nil : "\(String(localized: "exhibitions.exhibitItems", defaultValue: "Exhibit Items")): \(preset.exhibitItems)",
            preset.organizer.isEmpty ? nil : "\(String(localized: "exhibitions.organizer", defaultValue: "Host")): \(preset.organizer)",
            preset.supervisor.isEmpty ? nil : "\(String(localized: "exhibitions.supervisor", defaultValue: "Organizer")): \(preset.supervisor)",
            preset.contact.isEmpty ? nil : "\(String(localized: "exhibitions.contact", defaultValue: "Contact")): \(preset.contact)",
            preset.homepage.isEmpty ? nil : "\(String(localized: "exhibitions.homepage", defaultValue: "Homepage")): \(preset.homepage)"
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
    }

    private func reminderNotes(detail: String, assignees: [String]) -> String {
        [
            detail.isEmpty ? nil : detail,
            assignees.isEmpty ? nil : "\(String(localized: "template.taskForm.assignee", defaultValue: "담당자")): \(assignees.joined(separator: ", "))"
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
    }
}

/// Opens the work log a calendar event or reminder link points to. Links look like
/// `biznote://work-log/<note>/<event>` (iPhone/iPad), `biznote://work-log/event/<event>`
/// (Mac) or `biznote://work-log/task?name=<task>` (reminders).
enum WorkLogLink {
    @MainActor
    static func note(for url: URL, in context: ModelContext) -> Note? {
        guard url.scheme == "biznote", url.host == "work-log" else { return nil }
        let category = NoteCategory.workLog.rawValue
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.categoryRaw == category })
        guard let notes = try? context.fetch(descriptor) else { return nil }
        let logs = notes.compactMap { note in workLog(of: note).map { (note: note, data: $0) } }
            .sorted { $0.data.date > $1.data.date }

        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.first == "task" {
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "name" }?.value ?? ""
            guard !name.isEmpty else { return nil }
            return logs.first { log in log.data.workItems.contains { taskKey($0.task) == name } }?.note
        }
        if parts.count == 2, let noteID = UUID(uuidString: parts[0]),
           let note = notes.first(where: { $0.id == noteID }) {
            return note
        }
        guard let eventID = parts.last.flatMap(UUID.init(uuidString:)) else { return nil }
        return logs.first { log in log.data.majorEvents.contains { $0.id == eventID } }?.note
    }

    /// A task's name compared without case or extra spaces.
    static func taskKey(_ task: String) -> String {
        task.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func workLog(of note: Note) -> WorkLogTemplateData? {
        TemplateCoder.decode(WorkLogTemplateData.self, from: note.templateData)
    }
}
