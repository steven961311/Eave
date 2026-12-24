import AppKit
import EventKit

struct TodoItem: Identifiable, Equatable {
    let id: String
    var title: String
    var done: Bool
    var due: Date?
    var urgent: Bool
}

struct ReminderListInfo: Identifiable, Equatable {
    let id: String
    let title: String
}

/// 透過 EventKit 與「提醒事項」雙向同步單一個 list。
@MainActor
final class ReminderStore: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var lists: [ReminderListInfo] = []
    @Published private(set) var selectedListID: String?
    @Published private(set) var items: [TodoItem] = []

    private let ek = EKEventStore()
    private var calendar: EKCalendar?
    private var byID: [String: EKReminder] = [:]
    private var observing = false
    private let listKey = "selectedReminderListID"

    override init() {
        super.init()
        selectedListID = UserDefaults.standard.string(forKey: listKey)
    }

    var currentListName: String {
        lists.first(where: { $0.id == selectedListID })?.title ?? "提醒事項"
    }

    var remainingCount: Int { items.filter { !$0.done }.count }

    func start() {
        // macOS 14 換了一套權限 API；13 用舊的。
        if #available(macOS 14.0, *) {
            ek.requestFullAccessToReminders { granted, _ in
                Task { @MainActor in
                    self.accessResolved(granted)
                }
            }
        } else {
            ek.requestAccess(to: .reminder) { granted, _ in
                Task { @MainActor in
                    self.accessResolved(granted)
                }
            }
        }
    }

    private func accessResolved(_ granted: Bool) {
        access = granted ? .granted : .denied
        if granted {
            observe()
            refresh()
        }
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(storeChanged),
            name: .EKEventStoreChanged, object: ek)
    }

    @objc private func storeChanged() {
        refresh()
    }

    func selectList(_ id: String) {
        selectedListID = id
        UserDefaults.standard.set(id, forKey: listKey)
        refresh()
    }

    func refresh() {
        guard access == .granted else { return }
        let cals = ek.calendars(for: .reminder)
        lists = cals.map { ReminderListInfo(id: $0.calendarIdentifier, title: $0.title) }

        let chosen = cals.first(where: { $0.calendarIdentifier == selectedListID })
            ?? ek.defaultCalendarForNewReminders()
            ?? cals.first
        calendar = chosen
        guard let chosen else {
            items = []
            byID = [:]
            return
        }
        if selectedListID != chosen.calendarIdentifier {
            selectedListID = chosen.calendarIdentifier
        }

        let predicate = ek.predicateForReminders(in: [chosen])
        ek.fetchReminders(matching: predicate) { found in
            let reminders = found ?? []
            Task { @MainActor in
                self.apply(reminders)
            }
        }
    }

    private func isUrgent(_ r: EKReminder) -> Bool {
        r.priority >= 1 && r.priority <= 4
    }

    private func apply(_ reminders: [EKReminder]) {
        // 未完成的全部顯示；已完成的只留最近一天內的，方便反悔。
        let dayAgo = Date().addingTimeInterval(-86_400)
        let visible = reminders.filter { r in
            !r.isCompleted || (r.completionDate ?? .distantPast) > dayAgo
        }
        var map: [String: EKReminder] = [:]
        for r in visible { map[r.calendarItemIdentifier] = r }
        byID = map

        let sorted = visible.sorted { a, b in
            let ua = isUrgent(a) && !a.isCompleted
            let ub = isUrgent(b) && !b.isCompleted
            if ua != ub { return ua }
            return (a.creationDate ?? .distantPast) < (b.creationDate ?? .distantPast)
        }
        items = sorted.map { r in
            var due: Date?
            if let comps = r.dueDateComponents {
                due = Calendar.current.date(from: comps)
            }
            return TodoItem(
                id: r.calendarItemIdentifier,
                title: r.title ?? "",
                done: r.isCompleted,
                due: due,
                urgent: isUrgent(r))
        }
    }

    // MARK: - 修改

    private func save(_ r: EKReminder) {
        do {
            try ek.save(r, commit: true)
        } catch {
            NSLog("Eave: 儲存提醒事項失敗 \(error.localizedDescription)")
        }
        refresh()
    }

    func toggle(_ item: TodoItem) {
        guard let r = byID[item.id] else { return }
        r.isCompleted = !r.isCompleted
        save(r)
    }

    func rename(_ item: TodoItem, to title: String) {
        guard let r = byID[item.id] else { return }
        r.title = title
        save(r)
    }

    func setUrgent(_ item: TodoItem, _ urgent: Bool) {
        guard let r = byID[item.id] else { return }
        r.priority = urgent ? 1 : 0   // 1 = 提醒事項的「高」優先順序
        save(r)
    }

    func setDue(_ item: TodoItem, _ date: Date?) {
        guard let r = byID[item.id] else { return }
        applyDue(date, to: r)
        save(r)
    }

    private func applyDue(_ date: Date?, to r: EKReminder) {
        if let alarms = r.alarms {
            for alarm in alarms { r.removeAlarm(alarm) }
        }
        if let date {
            r.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: date)
            r.addAlarm(EKAlarm(absoluteDate: date))
        } else {
            r.dueDateComponents = nil
        }
    }

    func delete(_ item: TodoItem) {
        guard let r = byID[item.id] else { return }
        do {
            try ek.remove(r, commit: true)
        } catch {
            NSLog("Eave: 刪除提醒事項失敗 \(error.localizedDescription)")
        }
        refresh()
    }

    /// 新增提醒事項。開頭的「!」代表緊急；句子裡的日期時間會被辨識成到期時間。
    func add(_ raw: String) {
        guard let calendar else { return }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        var urgent = false
        while let first = text.first, first == "!" || first == "！" {
            urgent = true
            text.removeFirst()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }

        var due: Date?
        var title = text
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            if let match = detector.firstMatch(in: text, options: [], range: range), let date = match.date {
                let stripped = ns.replacingCharacters(in: match.range, with: " ")
                    .replacingOccurrences(of: "  ", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                if !stripped.isEmpty {
                    due = date
                    title = stripped
                }
            }
        }

        let r = EKReminder(eventStore: ek)
        r.calendar = calendar
        r.title = title
        r.priority = urgent ? 1 : 0
        if let due { applyDue(due, to: r) }
        save(r)
    }
}
