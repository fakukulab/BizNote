import EventKit
import SwiftUI
import SwiftData
import UIKit

struct WorkLogTemplateSection: View {
    @Bindable var note: Note
    var onChange: () -> Void

    @AppStorage(CalendarReminderSyncService.workLogCalendarSyncKey) private var syncWorkLogEventsWithCalendar = false

    @State private var data: WorkLogTemplateData
    @State private var eventDraft: WorkLogTemplateData.MajorEvent?
    @State private var pendingEventDraft: WorkLogTemplateData.MajorEvent?
    @State private var isSyncingEvent = false
    @State private var showCalendarError = false
    @State private var eventSaveFailed = false
    @State private var calendarEvents: [CalendarReminderSyncService.WorkLogCalendarEvent] = []
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isReadyForSheetPresentation) private var isReadyForSheetPresentation
    @FocusState private var focusedTaskID: UUID?
    @State private var editingWorkItemOrder: [UUID]?

    @Query(
        filter: #Predicate<Note> { $0.categoryRaw == "meeting_minutes" },
        sort: \Note.updatedAt,
        order: .reverse
    )
    private var meetings: [Note]

    private var displayedWorkItems: [WorkLogTemplateData.WorkItem] {
        guard let editingWorkItemOrder else { return data.orderedWorkItems }
        return editingWorkItemOrder.compactMap { id in data.workItems.first { $0.id == id } }
    }

    private var sameDayMeetings: [Note] {
        meetings
            .filter { Calendar.current.isDate($0.contentDate, inSameDayAs: data.date) }
            .sorted { $0.contentDate < $1.contentDate }
    }

    init(note: Note, onChange: @escaping () -> Void) {
        self.note = note
        self.onChange = onChange
        _data = State(initialValue: TemplateCoder.decode(WorkLogTemplateData.self, from: note.templateData) ?? .init())
    }

    var body: some View {
        Group {
            Section(String(localized: "template.workLog.date")) {
                DatePicker(
                    String(localized: "template.workLog.date"),
                    selection: Binding(
                        get: { data.date },
                        set: { newDate in
                            data.date = newDate
                            updateTitle(for: newDate)
                        }
                    ),
                    displayedComponents: [.date]
                )
                .labelsHidden()
            }

            majorEventsSection

            if !sameDayMeetings.isEmpty {
                Section(String(localized: "template.workLog.sameDayMeetings")) {
                    ForEach(sameDayMeetings) { m in
                        NavigationLink(value: m.persistentModelID) {
                            Label(m.title.isEmpty ? String(localized: "category.meetingMinutes") : m.title,
                                  systemImage: "person.2.fill")
                        }
                    }
                }
            }

            Section(String(localized: "template.workLog.items")) {
                ForEach(displayedWorkItems) { item in
                    VStack(alignment: .leading, spacing: 16) {
                        WorkLogStatusPicker(status: workItemBinding(item, \.status))

                        TextField(String(localized: "template.workLog.itemPlaceholder"),
                                  text: workItemBinding(item, \.task))
                            .focused($focusedTaskID, equals: item.id)
                            .submitLabel(.done)
                            .onSubmit { focusedTaskID = nil }
                    }
                    .padding(.vertical, 8)
                }
                .onDelete { offsets in
                    let items = displayedWorkItems
                    let removed = Set(offsets.compactMap { items.indices.contains($0) ? items[$0].id : nil })
                    data.workItems.removeAll { removed.contains($0.id) }
                }

                Button {
                    var item = WorkLogTemplateData.WorkItem()
                    item.status = .todo
                    editingWorkItemOrder = displayedWorkItems.map(\.id) + [item.id]
                    data.workItems.append(item)
                    focusedTaskID = item.id
                } label: {
                    Label(String(localized: "action.add"), systemImage: "plus.circle.fill")
                }
                .padding(.top, 12)
            }

            Section(String(localized: "template.workLog.achievements")) {
                WorkLogBulletEditor(text: $data.achievements, label: String(localized: "template.workLog.achievements"))
            }

            Section(String(localized: "template.workLog.issues")) {
                WorkLogBulletEditor(text: $data.issues, label: String(localized: "template.workLog.issues"))
            }

            Section {
                WorkLogBulletEditor(text: $data.nextTodos, label: String(localized: "template.workLog.nextTodos"))
            } header: {
                Text(String(localized: "template.workLog.nextTodos"))
            } footer: {
                Text(String(localized: "template.workLog.nextTodosHint"))
                    .font(.caption)
            }
        }
        .onAppear {
            data.syncAchievementsFromCompletedItems(
                previousItems: data.workItems.filter { $0.lastSyncedAchievementText != nil }
            )
        }
        .task(id: scenePhase) {
            if scenePhase == .active { refreshCalendarEvents() }
        }
        .onChange(of: syncWorkLogEventsWithCalendar) { _, enabled in
            if enabled { refreshCalendarEvents() } else { calendarEvents = [] }
        }
        .onChange(of: data.date) { _, _ in
            loadCalendarEvents()
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            if scenePhase == .active { refreshCalendarEvents() }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                focusedTaskID = nil
                editingWorkItemOrder = nil
            }
        }
        .onChange(of: focusedTaskID) { _, focused in
            if focused == nil {
                editingWorkItemOrder = nil
            } else if editingWorkItemOrder == nil {
                editingWorkItemOrder = data.orderedWorkItems.map(\.id)
            }
        }
        .onChange(of: data.workItems) { previousItems, _ in
            data.syncAchievementsFromCompletedItems(previousItems: previousItems)
        }
        .onChange(of: data) { previous, current in
            note.templateData = TemplateCoder.encode(data)
            onChange()
            if previous.workItems != current.workItems || previous.date != current.date {
                syncReminders()
            }
        }
        .onChange(of: isReadyForSheetPresentation) { _, ready in
            guard ready, let pendingEventDraft else { return }
            self.pendingEventDraft = nil
            eventDraft = pendingEventDraft
        }
    }

    private var majorEventsSection: some View {
        Section(String(localized: "workLog.majorEvents", defaultValue: "Key Events")) {
            ForEach(data.majorEvents) { entry in
                Button {
                    openEvent(entry)
                } label: {
                    WorkLogEventSummary(entry: entry)
                }
                .disabled(isSyncingEvent)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        removeEvent(entry)
                    } label: {
                        Label(String(localized: "action.delete"), systemImage: "trash")
                    }
                }
            }

            // Events entered directly in Calendar on this day; edit them in Calendar.
            ForEach(calendarEvents) { event in
                WorkLogEventSummary(
                    entry: .init(title: event.title, location: event.location, details: event.notes,
                                 startDate: event.isAllDay ? nil : event.start,
                                 endDate: event.isAllDay ? nil : event.end),
                    systemImage: "calendar.badge.clock",
                    isAllDay: event.isAllDay
                )
            }

            Button {
                let calendar = Calendar.current
                let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: data.date) ?? data.date
                openEvent(.init(startDate: start, endDate: start.addingTimeInterval(3600)))
            } label: {
                Label(String(localized: "workLog.schedule", defaultValue: "Event"), systemImage: "plus")
            }
            .disabled(isSyncingEvent)
            .sheet(item: $eventDraft, onDismiss: {
                showCalendarError = eventSaveFailed
                eventSaveFailed = false
            }) { entry in
                WorkLogEventEditor(entry: entry, fallbackDate: data.date, isSaving: isSyncingEvent) { draft in
                    saveEvent(draft)
                }
                .interactiveDismissDisabled(isSyncingEvent)
            }
            .alert(String(localized: "workLog.calendarError", defaultValue: "Calendar sync failed"),
                   isPresented: $showCalendarError) {
                Button(String(localized: "action.ok", defaultValue: "OK"), role: .cancel) {}
            } message: {
                Text(String(localized: "workLog.calendarError.hint",
                            defaultValue: "Check Calendar access in Settings and try again. Your work log is saved."))
            }
        }
    }

    private func loadCalendarEvents() {
        let events = CalendarReminderSyncService.shared.calendarEvents(forWorkLogDate: data.date)
        if events != calendarEvents {
            calendarEvents = events
        }
    }

    private func refreshCalendarEvents() {
        loadCalendarEvents()
        guard !isSyncingEvent, eventDraft == nil, pendingEventDraft == nil else { return }
        let refreshed = CalendarReminderSyncService.shared.refreshWorkLogEvents(data.majorEvents, in: note.id)
        if refreshed != data.majorEvents {
            data.majorEvents = refreshed
        }
    }

    private func openEvent(_ entry: WorkLogTemplateData.MajorEvent) {
        if isReadyForSheetPresentation {
            eventDraft = entry
        } else {
            pendingEventDraft = entry
        }
    }

    private func saveEvent(_ draft: WorkLogTemplateData.MajorEvent) {
        guard !isSyncingEvent else { return }
        isSyncingEvent = true
        let noteID = note.id
        let shouldSync = syncWorkLogEventsWithCalendar
        Task {
            let synced = shouldSync
                ? await CalendarReminderSyncService.shared.syncWorkLogEvent(draft, in: noteID)
                : nil
            var saved = synced ?? draft
            if shouldSync && synced == nil {
                saved.hasPendingCalendarChanges = true
            }
            if let index = data.majorEvents.firstIndex(where: { $0.id == draft.id }) {
                data.majorEvents[index] = saved
            } else {
                data.majorEvents.append(saved)
            }
            note.templateData = TemplateCoder.encode(data)
            onChange()
            isSyncingEvent = false
            eventSaveFailed = shouldSync && syncWorkLogEventsWithCalendar && synced == nil
            eventDraft = nil
        }
    }

    private func removeEvent(_ entry: WorkLogTemplateData.MajorEvent) {
        guard !isSyncingEvent else { return }
        isSyncingEvent = true
        let noteID = note.id
        Task {
            if await CalendarReminderSyncService.shared.removeWorkLogEvent(entry, in: noteID) {
                data.majorEvents.removeAll { $0.id == entry.id }
            } else {
                showCalendarError = true
            }
            isSyncingEvent = false
        }
    }

    private func workItemBinding<Value>(
        _ item: WorkLogTemplateData.WorkItem,
        _ keyPath: WritableKeyPath<WorkLogTemplateData.WorkItem, Value>
    ) -> Binding<Value> {
        Binding {
            (data.workItems.first { $0.id == item.id } ?? item)[keyPath: keyPath]
        } set: { value in
            guard let index = data.workItems.firstIndex(where: { $0.id == item.id }) else { return }
            data.workItems[index][keyPath: keyPath] = value
        }
    }

    private func syncReminders() {
        for item in data.workItems where !item.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let itemID = item.id
            Task {
                let reminderID = await CalendarReminderSyncService.shared.syncWorkLogReminder(
                    itemID: itemID,
                    task: item.task,
                    statusText: item.status.localizedName,
                    logDate: data.date,
                    isCompleted: item.status == .done,
                    existingIdentifier: item.reminderIdentifier
                )
                guard let reminderID,
                      let index = data.workItems.firstIndex(where: { $0.id == itemID }),
                      data.workItems[index].reminderIdentifier != reminderID else { return }
                data.workItems[index].reminderIdentifier = reminderID
            }
        }
    }

    private func updateTitle(for date: Date) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        note.title = "\(formatter.string(from: date)) \(NoteCategory.workLog.localizedName)"
    }

}

private struct WorkLogStatusPicker: UIViewRepresentable {
    typealias Status = WorkLogTemplateData.WorkItem.TaskStatus

    @Binding var status: Status
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(status: $status) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: Status.allCases.map(\.localizedName))
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.accessibilityLabel = String(localized: "workLog.taskStatus", defaultValue: "Task status")
        control.addTarget(context.coordinator, action: #selector(Coordinator.selectStatus(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.status = $status
        control.isEnabled = isEnabled
        control.selectedSegmentIndex = Status.allCases.firstIndex(of: status) ?? UISegmentedControl.noSegment
        let color: UIColor
        switch status {
        case .todo: color = .systemPurple
        case .inProgress: color = .systemBlue
        case .done: color = .systemGreen
        }
        control.setTitleTextAttributes([.foregroundColor: color], for: .selected)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: uiView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject {
        var status: Binding<Status>

        init(status: Binding<Status>) {
            self.status = status
        }

        @objc func selectStatus(_ control: UISegmentedControl) {
            let index = control.selectedSegmentIndex
            guard Status.allCases.indices.contains(index) else { return }
            status.wrappedValue = Status.allCases[index]
        }
    }
}

/// One line per event: title, time (with month and day only when it runs into another day),
/// place, then notes. The title
/// keeps priority and the rest truncates; VoiceOver reads the full text.
private struct WorkLogEventSummary: View {
    let entry: WorkLogTemplateData.MajorEvent
    var systemImage = "calendar"
    var isAllDay = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
            Text(title)
                .foregroundStyle(.primary)
                .layoutPriority(2)
            if let time {
                Text(time)
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            if let location = trimmed(entry.location) {
                Label(location, systemImage: "mappin")
                    .labelStyle(.titleAndIcon)
            }
            if let details = trimmed(entry.details) {
                Text(details)
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        entry.title.isEmpty ? String(localized: "workLog.majorEvent") : entry.title
    }

    private var time: String? {
        let format = Date.FormatStyle(date: .omitted, time: .shortened)
        switch (entry.startDate, entry.endDate) {
        case let (start?, end?) where end != start:
            guard Calendar.current.isDate(start, inSameDayAs: end) else {
                // Runs into another day: month and day (no year) on both ends.
                let withDay = Date.FormatStyle().month(.abbreviated).day().hour().minute()
                return "\(start.formatted(withDay)) – \(end.formatted(withDay))"
            }
            return "\(start.formatted(format)) – \(end.formatted(format))"
        case let (start?, _):
            return start.formatted(format)
        case let (nil, end?):
            return end.formatted(format)
        default:
            return isAllDay ? String(localized: "workLog.event.allDay", defaultValue: "종일") : nil
        }
    }

    private func trimmed(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).first ?? ""
        return value.isEmpty ? nil : value
    }
}

private struct WorkLogEventEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkLogTemplateData.MajorEvent
    @State private var start: Date
    @State private var end: Date
    var isSaving: Bool
    var onSave: (WorkLogTemplateData.MajorEvent) -> Void

    init(entry: WorkLogTemplateData.MajorEvent, fallbackDate: Date, isSaving: Bool,
         onSave: @escaping (WorkLogTemplateData.MajorEvent) -> Void) {
        let start = entry.startDate ?? fallbackDate
        _draft = State(initialValue: entry)
        _start = State(initialValue: start)
        _end = State(initialValue: entry.endDate ?? start.addingTimeInterval(3600))
        self.isSaving = isSaving
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(String(localized: "workLog.eventTitle", defaultValue: "Event title"), text: $draft.title)
                DatePicker(String(localized: "workLog.eventStart", defaultValue: "Starts"), selection: $start)
                    .onChange(of: start) { previous, current in
                        end = current.addingTimeInterval(max(60, end.timeIntervalSince(previous)))
                    }
                DatePicker(String(localized: "workLog.eventEnd", defaultValue: "Ends"), selection: $end, in: start...)
                TextField("workLog.eventLocation", text: Binding(
                    get: { draft.location ?? "" },
                    set: { draft.location = $0 }
                ))
                TextField("workLog.eventDetails", text: Binding(
                    get: { draft.details ?? "" },
                    set: { draft.details = $0 }
                ), axis: .vertical)
                .lineLimit(2...5)
            }
            .disabled(isSaving)
            .navigationTitle(String(localized: "workLog.majorEvent", defaultValue: "Key Event"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "action.cancel")) { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "action.save")) {
                        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.location = draft.location?.trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.details = draft.details?.trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.startDate = start
                        draft.endDate = end
                        onSave(draft)
                    }
                    .disabled(isSaving || end <= start || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct WorkLogBulletEditor: View {
    @Binding var text: String
    let label: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if isEnabled {
            WorkLogBulletTextView(text: $text, label: label)
        } else {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: .newlines).filter { !$0.isEmpty }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").accessibilityHidden(true)
                        Text(lines[index])
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}

private struct WorkLogBulletTextView: UIViewRepresentable {
    @Binding var text: String
    let label: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> UITextView {
        let editor = UITextView()
        editor.delegate = context.coordinator
        editor.backgroundColor = .clear
        editor.isScrollEnabled = false
        editor.adjustsFontForContentSizeCategory = true
        editor.textContainer.lineFragmentPadding = 0
        editor.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        editor.accessibilityLabel = label
        return editor
    }

    func updateUIView(_ editor: UITextView, context: Context) {
        context.coordinator.text = $text
        guard context.coordinator.loadedText != text || context.coordinator.dynamicTypeSize != dynamicTypeSize else { return }
        context.coordinator.loadedText = text
        context.coordinator.dynamicTypeSize = dynamicTypeSize

        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 4
        style.headIndent = 12
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: UIColor.label,
            .paragraphStyle: style
        ]
        let selection = editor.selectedRange
        editor.attributedText = NSAttributedString(
            string: Coordinator.lines(in: text).map { Coordinator.bullet + $0 }.joined(separator: "\n"),
            attributes: attributes
        )
        editor.typingAttributes = attributes
        let length = editor.attributedText.length
        let location = min(max(selection.location, 2), length)
        editor.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(44, ceil(size.height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        static let bullet = "• "
        var text: Binding<String>
        var loadedText: String?
        var dynamicTypeSize: DynamicTypeSize?
        private var isApplyingEdit = false

        init(text: Binding<String>) {
            self.text = text
        }

        static func lines(in text: String) -> [String] {
            text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        }

        func textView(_ editor: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            guard !isApplyingEdit, editor.markedTextRange == nil,
                  editor.undoManager?.isUndoing != true, editor.undoManager?.isRedoing != true else { return true }

            let display = (editor.text ?? "") as NSString
            let markerLength = (Self.bullet as NSString).length
            let start = display.lineRange(for: NSRange(location: range.location, length: 0)).location
            let protectedEnd = display.substring(from: start).hasPrefix(Self.bullet) ? start + markerLength : start
            let location = max(range.location, protectedEnd)
            var edit = NSRange(location: location, length: max(0, NSMaxRange(range) - location))

            if replacement.isEmpty, range.length == 1, start > 0,
               range.location == protectedEnd - 1, editor.selectedRange.location == protectedEnd {
                edit = NSRange(location: start - 1, length: markerLength + 1)
            } else if range.length > 0, NSMaxRange(range) < display.length,
                      display.substring(with: NSRange(location: NSMaxRange(range) - 1, length: 1)) == "\n",
                      display.substring(from: NSMaxRange(range)).hasPrefix(Self.bullet) {
                edit.length += markerLength
            }

            let formatted = Self.lines(in: replacement).joined(separator: "\n" + Self.bullet)
            guard edit != range || formatted != replacement else { return true }
            guard edit.length > 0 || !formatted.isEmpty,
                  let lower = editor.position(from: editor.beginningOfDocument, offset: edit.location),
                  let upper = editor.position(from: lower, offset: edit.length),
                  let target = editor.textRange(from: lower, to: upper) else { return false }
            isApplyingEdit = true
            editor.replace(target, withText: formatted)
            let caret = edit.location + (formatted as NSString).length
            editor.selectedRange = NSRange(location: caret, length: 0)
            isApplyingEdit = false
            textViewDidChange(editor)
            return false
        }

        func textViewDidChange(_ editor: UITextView) {
            guard editor.markedTextRange == nil else { return }
            let plain = Self.lines(in: editor.text ?? "").map {
                $0.hasPrefix(Self.bullet) ? String($0.dropFirst(Self.bullet.count)) : $0
            }.joined(separator: "\n")
            loadedText = plain
            if text.wrappedValue != plain { text.wrappedValue = plain }
            editor.invalidateIntrinsicContentSize()
        }
    }
}
