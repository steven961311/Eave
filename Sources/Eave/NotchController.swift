import AppKit
import Combine
import SwiftUI

enum PanelTab {
    case todo
    case notes
}

/// 一個螢幕上的瀏海（或水滴）的狀態。設定類的欄位由 NotchController 同步到每個螢幕。
@MainActor
final class NotchModel: ObservableObject {
    @Published var isOpen = false
    @Published var tab: PanelTab = .todo
    @Published var isHovering = false
    @Published var hasNotch = true
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var panelSize = CGSize(width: 560, height: 400) {
        didSet {
            UserDefaults.standard.set(Double(panelSize.width), forKey: "panelWidth")
            UserDefaults.standard.set(Double(panelSize.height), forKey: "panelHeight")
        }
    }
    @Published var showCount = true {
        didSet { UserDefaults.standard.set(showCount, forKey: "showCount") }
    }
    @Published var hotkeyDisplay = Hotkey.fallback.display

    /// 無瀏海螢幕的水滴：弧頂相對螢幕中央的水平位移，以及往下鼓出的高度。
    @Published var dropX: CGFloat = 0
    @Published var dropH: CGFloat = 0

    var toggle: () -> Void = {}
    var close: () -> Void = {}
    var openSettings: () -> Void = {}
    var setHotkey: (Hotkey) -> Void = { _ in }
    var dropletHover: (CGPoint?) -> Void = { _ in }

    /// 收合時在瀏海兩側多出來、用來顯示圖示和數量的寬度。
    var earWidth: CGFloat { showCount ? 30 : 0 }

    var collapsedSize: CGSize {
        if !hasNotch {
            // 無瀏海螢幕平常沒有黑色本體，展開時從上緣中央長出來。
            return CGSize(width: 110, height: 0)
        }
        return CGSize(width: notchSize.width + earWidth * 2 + (isHovering ? 22 : 0),
                      height: notchSize.height + (isHovering ? 7 : 0))
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 讓面板不是 key window 時，第一下點擊也能直接作用在按鈕上。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 無瀏海螢幕上感應滑鼠的區域寬度（水滴在這個範圍內活動）。
let dropletZoneWidth: CGFloat = 300

// MARK: - 單一螢幕

@MainActor
final class ScreenNotch {
    let model = NotchModel()
    let screen: NSScreen
    private let panel: NotchPanel
    private let notes: NotesStore
    private let store: ReminderStore
    private var shrinkTask: Task<Void, Never>?
    private(set) var opening = false
    private let shadowMargin: CGFloat = 40
    private var topOffset: CGFloat = 0

    // 水滴的彈簧模擬
    private var dropletActive = false
    private var simTimer: Timer?
    private var pos = CGPoint.zero      // x = 水平位移, y = 高度
    private var vel = CGPoint.zero
    private var target = CGPoint.zero

    /// 即將展開時通知管理者，讓其他螢幕的面板先收起來。
    var willOpen: (ScreenNotch) -> Void = { _ in }

    init(screen: NSScreen, store: ReminderStore, notes: NotesStore, settings: NotchModel) {
        self.screen = screen
        self.store = store
        self.notes = notes
        panel = NotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)

        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)

        measure()
        // 無瀏海螢幕上的 app 進全螢幕時不要出現，避免擋到影片或簡報。
        if model.hasNotch {
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        } else {
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }

        model.panelSize = settings.panelSize
        model.showCount = settings.showCount
        model.hotkeyDisplay = settings.hotkeyDisplay
        model.toggle = { [weak self] in self?.toggle() }
        model.close = { [weak self] in self?.setOpen(false) }
        model.dropletHover = { [weak self] point in self?.dropletHover(point) }

        let host = FirstMouseHostingView(rootView: NotchRootView(model: model, store: store, notes: notes))
        host.sizingOptions = []
        panel.contentView = host

        layout()
        panel.orderFrontRegardless()
    }

    var isOpenOrOpening: Bool { model.isOpen || opening }
    var isEditingText: Bool { panel.firstResponder is NSTextView }

    func endEditing() {
        panel.makeFirstResponder(nil)
    }

    func apply(settings: NotchModel) {
        if model.panelSize != settings.panelSize { model.panelSize = settings.panelSize }
        if model.showCount != settings.showCount { model.showCount = settings.showCount }
        if model.hotkeyDisplay != settings.hotkeyDisplay { model.hotkeyDisplay = settings.hotkeyDisplay }
        layout()
    }

    func tearDown() {
        shrinkTask?.cancel()
        simTimer?.invalidate()
        simTimer = nil
        if model.isOpen { notes.flush() }
        panel.orderOut(nil)
        panel.close()
    }

    private func measure() {
        let top = screen.safeAreaInsets.top
        // 測試用：在有瀏海的螢幕上強制使用水滴模式，並把它往下移到選單列下方才看得到。
        // 開啟：defaults write com.eave.app debugDroplet -bool true
        if top > 0, UserDefaults.standard.bool(forKey: "debugDroplet") {
            model.hasNotch = false
            model.notchSize = CGSize(width: 190, height: 24)
            topOffset = top
            return
        }
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: screen.frame.width - left.width - right.width + 4, height: top)
        } else {
            model.hasNotch = false
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            model.notchSize = CGSize(width: 190, height: max(24, min(bar, 32)))
        }
    }

    private func frame(open: Bool) -> NSRect {
        let w: CGFloat
        let h: CGFloat
        if open {
            w = max(model.panelSize.width, model.notchSize.width) + shadowMargin * 2
            h = model.panelSize.height + shadowMargin
        } else if model.hasNotch {
            w = model.notchSize.width + model.earWidth * 2 + 22 + 24
            h = model.notchSize.height + 7 + 10
        } else {
            // 平常只在螢幕最上緣留一條很薄的感應區；滑鼠碰到後才放大讓水滴有空間。
            w = dropletZoneWidth
            h = dropletActive ? 64 : 6
        }
        let width = (w / 2).rounded() * 2
        let height = h.rounded()
        return NSRect(x: (screen.frame.midX - width / 2).rounded(), y: screen.frame.maxY - topOffset - height, width: width, height: height)
    }

    private func layout() {
        panel.setFrame(frame(open: model.isOpen), display: true)
    }

    func toggle() {
        setOpen(!isOpenOrOpening)
    }

    func setOpen(_ open: Bool) {
        if open {
            guard !model.isOpen, !opening else { return }
        } else {
            guard model.isOpen || opening else { return }
            opening = false
        }
        shrinkTask?.cancel()
        if open {
            willOpen(self)
            // 水滴縮回去，由面板接手。
            dropletActive = false
            target.y = 0
            startSimulation()
            // 視窗放大這一步不能跟展開動畫混在同一個畫格，否則內容會從視窗角落滑進來。
            panel.setFrame(frame(open: true), display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            panel.makeKeyAndOrderFront(nil)
            store.refresh()
            opening = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.opening else { return }
                self.opening = false
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                    self.model.isHovering = false
                    self.model.isOpen = true
                }
            }
        } else {
            panel.makeFirstResponder(nil)
            notes.flush()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                model.isOpen = false
            }
            scheduleShrink(after: 400_000_000)
        }
    }

    /// 等動畫結束再把視窗縮回去，避免擋住下面的點擊。
    private func scheduleShrink(after nanoseconds: UInt64) {
        shrinkTask?.cancel()
        shrinkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard let self, !Task.isCancelled, !self.model.isOpen, !self.opening, !self.dropletActive else { return }
            self.panel.setFrame(self.frame(open: false), display: true)
        }
    }

    // MARK: 水滴

    /// 滑鼠在感應區裡的位置（左上角為原點）；nil 代表離開了。
    private func dropletHover(_ point: CGPoint?) {
        guard !model.hasNotch, !model.isOpen, !opening else { return }
        if let point {
            if !dropletActive {
                dropletActive = true
                shrinkTask?.cancel()
                panel.setFrame(frame(open: false), display: true)
            }
            let x = min(70, max(-70, point.x - dropletZoneWidth / 2))
            let h = min(30, max(18, 18 + point.y * 0.25))
            target = CGPoint(x: x, y: h)
        } else {
            dropletActive = false
            target.y = 0
            scheduleShrink(after: 500_000_000)
        }
        startSimulation()
    }

    private func startSimulation() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pos = target
            vel = .zero
            model.dropX = pos.x
            model.dropH = max(0, pos.y)
            return
        }
        guard simTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        simTimer = timer
    }

    private func tick() {
        vel.x = (vel.x + (target.x - pos.x) * 0.16) * 0.74
        vel.y = (vel.y + (target.y - pos.y) * 0.2) * 0.64
        pos.x += vel.x
        pos.y += vel.y
        let settled = abs(target.x - pos.x) < 0.2 && abs(target.y - pos.y) < 0.2
            && abs(vel.x) < 0.2 && abs(vel.y) < 0.2
        if settled {
            pos = target
            vel = .zero
            simTimer?.invalidate()
            simTimer = nil
        }
        model.dropX = pos.x
        model.dropH = max(0, pos.y)
    }
}

// MARK: - 管理所有螢幕

@MainActor
final class NotchController: NSObject {
    /// 設定視窗綁定的那一份設定；改動後同步到每個螢幕。
    private let settingsModel = NotchModel()
    private let store: ReminderStore
    private let notes: NotesStore
    private var notches: [ScreenNotch] = []
    private var settings: SettingsController?
    private var cancellables: Set<AnyCancellable> = []
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(store: ReminderStore, notes: NotesStore) {
        self.store = store
        self.notes = notes
        super.init()

        let defaults = UserDefaults.standard
        let w = defaults.double(forKey: "panelWidth")
        let h = defaults.double(forKey: "panelHeight")
        if w >= 440 && h >= 300 {
            settingsModel.panelSize = CGSize(width: w, height: h)
        }
        if defaults.object(forKey: "showCount") != nil {
            settingsModel.showCount = defaults.bool(forKey: "showCount")
        }

        settings = SettingsController(model: settingsModel, store: store, notes: notes)

        // 快捷鍵：讀取存過的設定，沒有就用預設的 ⌥ Space。
        var hotkey = Hotkey.fallback
        if defaults.object(forKey: "hotkeyCode") != nil, let display = defaults.string(forKey: "hotkeyDisplay") {
            hotkey = Hotkey(
                keyCode: UInt32(defaults.integer(forKey: "hotkeyCode")),
                carbonModifiers: UInt32(defaults.integer(forKey: "hotkeyModifiers")),
                display: display)
        }
        settingsModel.hotkeyDisplay = hotkey.display
        HotkeyManager.shared.onPressed = { [weak self] in self?.toggleAtMouse() }
        HotkeyManager.shared.register(hotkey)
        settingsModel.setHotkey = { [weak self] newHotkey in
            UserDefaults.standard.set(Int(newHotkey.keyCode), forKey: "hotkeyCode")
            UserDefaults.standard.set(Int(newHotkey.carbonModifiers), forKey: "hotkeyModifiers")
            UserDefaults.standard.set(newHotkey.display, forKey: "hotkeyDisplay")
            self?.settingsModel.hotkeyDisplay = newHotkey.display
            HotkeyManager.shared.register(newHotkey)
        }

        // 在設定裡調整大小或切換數量顯示時，每個螢幕跟著更新。
        settingsModel.$panelSize.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &cancellables)
        settingsModel.$showCount.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &cancellables)
        settingsModel.$hotkeyDisplay.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // 點面板以外的地方就收合。
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.openNotch?.setOpen(false)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // ⌘, 開啟設定。
            if event.keyCode == 43, event.modifierFlags.contains(.command) {
                self.settings?.show()
                return nil
            }
            guard event.keyCode == 53 else { return event }
            if self.settings?.isKey == true {
                self.settings?.close()
                return nil
            }
            guard let open = self.openNotch else { return event }
            // Esc：正在打字時先結束編輯，再按一次才收合。
            if open.isEditingText {
                open.endEditing()
            } else {
                open.setOpen(false)
            }
            return nil
        }
    }

    func show() {
        rebuild()
    }

    @objc private func screensChanged() {
        rebuild()
    }

    private var openNotch: ScreenNotch? {
        notches.first(where: { $0.isOpenOrOpening })
    }

    /// 螢幕配置改變（接上或拔掉外接螢幕）時，每個螢幕重新建立一個入口。
    private func rebuild() {
        for notch in notches {
            notch.tearDown()
        }
        notches = NSScreen.screens.map { screen in
            let notch = ScreenNotch(screen: screen, store: store, notes: notes, settings: settingsModel)
            notch.model.openSettings = { [weak self] in self?.settings?.show() }
            notch.model.setHotkey = settingsModel.setHotkey
            notch.willOpen = { [weak self] opened in
                guard let self else { return }
                for other in self.notches where other !== opened {
                    other.setOpen(false)
                }
            }
            return notch
        }
    }

    private func applySettings() {
        for notch in notches {
            notch.apply(settings: settingsModel)
        }
    }

    /// 快捷鍵：有面板開著就收合，否則在滑鼠所在的螢幕展開。
    private func toggleAtMouse() {
        if let open = openNotch {
            open.setOpen(false)
            return
        }
        let mouse = NSEvent.mouseLocation
        let target = notches.first(where: { NSMouseInRect(mouse, $0.screen.frame, false) }) ?? notches.first
        target?.setOpen(true)
    }
}
