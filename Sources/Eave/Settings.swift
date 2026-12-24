import AppKit
import SwiftUI

@MainActor
final class SettingsController: NSObject {
    private let model: NotchModel
    private let store: ReminderStore
    private let notes: NotesStore
    private var window: NSWindow?

    init(model: NotchModel, store: ReminderStore, notes: NotesStore) {
        self.model = model
        self.store = store
        self.notes = notes
        super.init()
    }

    var isKey: Bool {
        window?.isKeyWindow ?? false
    }

    func show() {
        if window == nil {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            created.title = "Eave 設定"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: SettingsView(model: model, store: store, notes: notes))
            window = created
        }
        guard let window else { return }
        // 放在螢幕右上，避開中間的面板，調大小時可以即時看到變化。
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: visible.maxX - window.frame.width - 24, y: visible.maxY - 24))
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        notes.ensureFolders()
    }

    func close() {
        window?.close()
    }
}

struct SettingsView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store: ReminderStore
    @ObservedObject var notes: NotesStore

    var body: some View {
        Form {
            Section("面板大小") {
                LabeledContent("寬度") {
                    HStack {
                        Slider(
                            value: Binding(
                                get: { Double(model.panelSize.width) },
                                set: { model.panelSize.width = CGFloat($0) }),
                            in: 440...760, step: 10)
                        Text("\(Int(model.panelSize.width))")
                            .monospacedDigit()
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                LabeledContent("高度") {
                    HStack {
                        Slider(
                            value: Binding(
                                get: { Double(model.panelSize.height) },
                                set: { model.panelSize.height = CGFloat($0) }),
                            in: 300...620, step: 10)
                        Text("\(Int(model.panelSize.height))")
                            .monospacedDigit()
                            .frame(width: 36, alignment: .trailing)
                    }
                }
            }
            Section("同步來源") {
                Picker("提醒事項 list", selection: Binding(
                    get: { store.selectedListID ?? "" },
                    set: { store.selectList($0) })) {
                    if store.lists.isEmpty {
                        Text("尚未讀取").tag("")
                    }
                    ForEach(store.lists) { list in
                        Text(list.title).tag(list.id)
                    }
                }
                Picker("備忘錄資料夾", selection: Binding(
                    get: { notes.selectedFolderID ?? "" },
                    set: { notes.selectFolder($0) })) {
                    if notes.folders.isEmpty {
                        Text("尚未讀取").tag("")
                    }
                    ForEach(notes.folders) { folder in
                        Text(folder.name).tag(folder.id)
                    }
                }
            }
            Section("快捷鍵") {
                LabeledContent("展開／收合面板") {
                    HotkeyRecorder(model: model)
                }
            }
            Section("收合時") {
                Toggle("在瀏海兩側顯示未完成數量", isOn: $model.showCount)
            }
            Section {
                Button("結束 Eave") {
                    NSApp.terminate(nil)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380, height: 480)
    }
}

/// 點一下之後按下新的組合鍵（至少要含 ⌘、⌥ 或 ⌃），Esc 取消。
struct HotkeyRecorder: View {
    @ObservedObject var model: NotchModel
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "請按下新的快捷鍵…" : model.hotkeyDisplay) {
            if recording {
                stop()
            } else {
                start()
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stop()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
                return nil
            }
            var carbon: UInt32 = 0
            var symbols = ""
            if flags.contains(.control) { carbon |= 0x1000; symbols += "⌃ " }
            if flags.contains(.option) { carbon |= 0x0800; symbols += "⌥ " }
            if flags.contains(.shift) { carbon |= 0x0200; symbols += "⇧ " }
            if flags.contains(.command) { carbon |= 0x0100; symbols += "⌘ " }
            let hotkey = Hotkey(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: carbon,
                display: symbols + HotkeyRecorder.keyName(event))
            model.setHotkey(hotkey)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func keyName(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            let chars = event.charactersIgnoringModifiers ?? ""
            return chars.isEmpty ? "Key \(event.keyCode)" : chars.uppercased()
        }
    }
}
