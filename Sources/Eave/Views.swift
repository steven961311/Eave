import AppKit
import SwiftUI

private let accent = Color.orange

// MARK: - 瀏海本體

struct NotchRootView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store: ReminderStore
    let notes: NotesStore

    var body: some View {
        let size = model.isOpen ? model.panelSize : model.collapsedSize
        let radius: CGFloat = model.isOpen ? 26 : (model.isHovering ? 15 : 10)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: radius,
            bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)

        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                shape.fill(Color.black)
                if model.isOpen {
                    PanelView(model: model, store: store, notes: notes)
                        .frame(width: model.panelSize.width, height: model.panelSize.height)
                        .transition(.opacity)
                } else if model.hasNotch {
                    CollapsedView(model: model, store: store)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .shadow(color: Color.black.opacity(model.isOpen ? 0.35 : 0), radius: 14, y: 8)

            if !model.hasNotch && !model.isOpen {
                DropletView(model: model, store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

struct CollapsedView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store: ReminderStore

    var body: some View {
        HStack(spacing: 0) {
            if model.showCount {
                Image(systemName: "checklist")
                    .font(.system(size: 11, weight: .semibold))
            }
            Spacer(minLength: 0)
            if model.showCount {
                Text("\(store.remainingCount)")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                model.isHovering = hovering
            }
        }
        .onTapGesture { model.toggle() }
    }
}

// MARK: - 無瀏海螢幕的水滴

/// 從螢幕上緣鼓出來的黑色凸起：底部黏在邊緣，弧頂跟著滑鼠。
struct DropletShape: Shape {
    var x: CGFloat
    var h: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard h > 0.5 else { return path }
        let center = rect.midX
        let apex = center + x
        let base = center + x * 0.75
        let left = base - 82
        let right = base + 82
        let leftWidth = apex - left
        let rightWidth = right - apex
        path.move(to: CGPoint(x: left, y: 0))
        path.addCurve(
            to: CGPoint(x: apex, y: h),
            control1: CGPoint(x: left + leftWidth * 0.5, y: 0),
            control2: CGPoint(x: apex - leftWidth * 0.36, y: h))
        path.addCurve(
            to: CGPoint(x: right, y: 0),
            control1: CGPoint(x: apex + rightWidth * 0.36, y: h),
            control2: CGPoint(x: right - rightWidth * 0.5, y: 0))
        path.closeSubpath()
        return path
    }
}

struct DropletView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store: ReminderStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 幾乎透明的底，讓整個感應區都收得到滑鼠。
            Color.black.opacity(0.01)
            DropletShape(x: model.dropX, h: model.dropH)
                .fill(Color.black)
            if model.showCount && model.dropH > 20 {
                Text("\(store.remainingCount)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                    .position(x: dropletZoneWidth / 2 + model.dropX, y: max(8, model.dropH * 0.5 - 1))
            }
        }
        .frame(width: dropletZoneWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                model.dropletHover(point)
            case .ended:
                model.dropletHover(nil)
            }
        }
        .onTapGesture { model.toggle() }
    }
}

// MARK: - 展開後的面板

struct PanelView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store: ReminderStore
    @ObservedObject var notes: NotesStore
    @State private var addTrigger = 0
    @AppStorage("notesSidebarVisible") private var sidebarVisible = true

    var body: some View {
        VStack(spacing: 8) {
            header
            Group {
                if model.tab == .todo {
                    todoBody
                } else {
                    NotesPane(notes: notes, sidebarVisible: sidebarVisible)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, model.notchSize.height + 8)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .overlay(alignment: .top) {
            // 再點一次瀏海的位置就收合。
            Color.clear
                .frame(width: 300, height: model.notchSize.height + 2)
                .contentShape(Rectangle())
                .onTapGesture { model.close() }
        }
    }

    @ViewBuilder
    private var todoBody: some View {
        switch store.access {
        case .granted:
            TodoPane(store: store, addTrigger: addTrigger)
        case .denied:
            AccessDeniedView()
        case .unknown:
            Text("正在等待提醒事項的存取權限…")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondary)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                tabButton("待辦事項", .todo)
                tabButton("筆記", .notes)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.1)))

            Spacer()

            if model.tab == .todo {
                iconButton("plus", "新增提醒事項") { addTrigger += 1 }
            } else {
                iconButton("sidebar.left", sidebarVisible ? "隱藏筆記列表" : "顯示筆記列表") {
                    sidebarVisible.toggle()
                }
                iconButton("plus", "新筆記") { notes.newNote() }
                if notes.selectedNoteID != nil {
                    iconButton("arrow.up.forward.app", "在備忘錄開啟") { notes.openInNotes() }
                    iconButton("trash", "刪除這則筆記") { notes.deleteSelected() }
                }
            }
            iconButton("slider.horizontal.3", "設定（⌘,）") { model.openSettings() }
        }
    }

    private func tabButton(_ title: String, _ tab: PanelTab) -> some View {
        let selected = model.tab == tab
        return Button {
            model.tab = tab
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.white.opacity(0.22) : Color.clear))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.secondary)
        .help(help)
    }
}

// MARK: - 筆記

struct NotesPane: View {
    @ObservedObject var notes: NotesStore
    let sidebarVisible: Bool

    var body: some View {
        Group {
            if notes.access == .denied {
                VStack(spacing: 12) {
                    Text("Eave 沒有控制「備忘錄」的權限")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("請到「系統設定 → 隱私權與安全性 → 自動化」，在 Eave 底下打開「備忘錄」。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                    Button("打開系統設定") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 10) {
                    if sidebarVisible {
                        sidebar.frame(width: 150)
                    }
                    editor
                }
            }
        }
        .onAppear { notes.activate() }
        .onDisappear { notes.deactivate() }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 3) {
                ForEach(notes.notes) { note in
                    let selected = note.id == notes.selectedNoteID
                    Button {
                        notes.select(note.id)
                    } label: {
                        Text(note.title.isEmpty ? "新筆記" : note.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.white.opacity(0.14) : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.white)
                }
            }
        }
    }

    private var editor: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.07))
            if notes.selectedNoteID == nil {
                Text(notes.loadedOnce ? "這個資料夾還沒有筆記，按上方的 ＋ 新增" : "正在讀取備忘錄…")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondary)
            } else {
                VStack(spacing: 0) {
                    if notes.isRich {
                        Text("這則筆記含有格式或附件，在 Eave 只能閱讀。要編輯請按上方的「在備忘錄開啟」。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                    }
                    MarkdownEditor(
                        text: Binding(
                            get: { notes.text },
                            set: { notes.updateText($0) }),
                        editable: !notes.isRich && !notes.isLoadingNote)
                        .id(notes.selectedNoteID ?? "")
                }
            }
        }
    }
}

struct AccessDeniedView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Eave 沒有提醒事項的存取權限")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
            Text("請到「系統設定 → 隱私權與安全性 → 提醒事項」允許 Eave，然後重新開啟。")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            Button("打開系統設定") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 待辦事項

struct TodoPane: View {
    @ObservedObject var store: ReminderStore
    let addTrigger: Int
    @State private var draft = ""
    @State private var expandedID: String?
    @FocusState private var newFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.items) { item in
                        TodoRow(item: item, store: store, expandedID: $expandedID)
                    }
                    newRow
                    // 點清單下方的空白處也能開始新增。
                    Color.clear
                        .frame(height: 80)
                        .contentShape(Rectangle())
                        .onTapGesture { newFocused = true }
                }
            }
        }
        .onChange(of: addTrigger) { _ in
            newFocused = true
        }
    }

    private var newRow: some View {
        HStack(spacing: 10) {
            Circle()
                .strokeBorder(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: 18, height: 18)
            TextField("新的提醒事項", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($newFocused)
                .onSubmit { submitDraft() }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 4)
    }

    private func submitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !text.isEmpty else {
            newFocused = false
            return
        }
        store.add(text)
        // 按 Enter 後留在輸入列，可以連續新增。
        DispatchQueue.main.async {
            newFocused = true
        }
    }
}

struct TodoRow: View {
    let item: TodoItem
    @ObservedObject var store: ReminderStore
    @Binding var expandedID: String?
    @State private var text: String
    @FocusState private var focused: Bool

    init(item: TodoItem, store: ReminderStore, expandedID: Binding<String?>) {
        self.item = item
        self._store = ObservedObject(wrappedValue: store)
        self._expandedID = expandedID
        self._text = State(initialValue: item.title)
    }

    private var isExpanded: Bool { expandedID == item.id }

    private var isOverdue: Bool {
        guard let due = item.due else { return false }
        return !item.done && due < Date()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    store.toggle(item)
                } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19))
                        .foregroundStyle(item.done ? accent : Color.gray)
                }
                .buttonStyle(.plain)

                if item.urgent && !item.done {
                    Text("!")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(Color.red)
                }

                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(item.done ? Color.secondary : Color.white)
                    .focused($focused)
                    .onSubmit { focused = false }

                if item.done {
                    // 已完成的項目：右邊直接給垃圾桶，一鍵刪除。
                    Button {
                        store.delete(item)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .frame(minWidth: 28, minHeight: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondary)
                    .help("刪除這個已完成的提醒事項")
                } else {
                    Button {
                        expandedID = isExpanded ? nil : item.id
                    } label: {
                        dueLabel
                            .padding(.horizontal, 8)
                            .frame(minWidth: 28, minHeight: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isExpanded ? Color.white.opacity(0.14) : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isOverdue ? Color.red : Color.secondary)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)

            if isExpanded && !item.done {
                detail
            }
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
        }
        .onChange(of: item.title) { newValue in
            if !focused { text = newValue }
        }
        .onChange(of: focused) { isFocused in
            if !isFocused { commit() }
        }
    }

    @ViewBuilder
    private var dueLabel: some View {
        if let due = item.due {
            Text(DueFormat.string(due)).font(.system(size: 12))
        } else {
            Image(systemName: "calendar").font(.system(size: 13))
        }
    }

    private var detail: some View {
        HStack(spacing: 6) {
            chip("! 緊急", active: item.urgent, tint: Color.red) {
                store.setUrgent(item, !item.urgent)
            }
            chip("今天", active: isDay(0), tint: accent) {
                store.setDue(item, DueFormat.day(offset: 0, keeping: item.due))
            }
            chip("明天", active: isDay(1), tint: accent) {
                store.setDue(item, DueFormat.day(offset: 1, keeping: item.due))
            }
            DatePicker(
                "",
                selection: Binding(
                    get: { item.due ?? DueFormat.day(offset: 0, keeping: nil) },
                    set: { store.setDue(item, $0) }),
                displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.field)
                .fixedSize()
            if item.due != nil {
                Button("無期限") {
                    store.setDue(item, nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Button("刪除") {
                store.delete(item)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Color.red)
        }
        .padding(.leading, 33)
        .padding(.trailing, 4)
        .padding(.bottom, 8)
    }

    private func chip(_ label: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(active ? tint : Color.white.opacity(0.12)))
                .foregroundStyle(active ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
    }

    private func isDay(_ offset: Int) -> Bool {
        guard let due = item.due else { return false }
        let cal = Calendar.current
        guard let target = cal.date(byAdding: .day, value: offset, to: Date()) else { return false }
        return cal.isDate(due, inSameDayAs: target)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            store.delete(item)
        } else if trimmed != item.title {
            store.rename(item, to: trimmed)
        }
    }
}

// MARK: - 日期

enum DueFormat {
    static func string(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "今天 \(time)" }
        if cal.isDateInTomorrow(date) { return "明天 \(time)" }
        if cal.isDateInYesterday(date) { return "昨天 \(time)" }
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return "\(formatter.string(from: date)) \(time)"
    }

    /// 今天起算第 offset 天，沿用原本的時間；原本沒有時間就用早上 9 點。
    static func day(offset: Int, keeping existing: Date?) -> Date {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date())) ?? Date()
        var hour = 9
        var minute = 0
        if let existing {
            hour = cal.component(.hour, from: existing)
            minute = cal.component(.minute, from: existing)
        }
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }
}
