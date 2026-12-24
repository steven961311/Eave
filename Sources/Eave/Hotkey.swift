import AppKit
import Carbon.HIToolbox

struct Hotkey: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    static let fallback = Hotkey(keyCode: 49, carbonModifiers: 0x0800, display: "⌥ Space")
}

/// 系統在快捷鍵被按下時呼叫的 C 回呼。
private func eaveHotkeyHandler(
    _ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    Task { @MainActor in
        HotkeyManager.shared.onPressed?()
    }
    return noErr
}

/// 全域快捷鍵（不需要輔助使用權限）。
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onPressed: (@MainActor () -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    func register(_ hotkey: Hotkey) {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4541_5645), id: 1)
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotkey.keyCode, hotkey.carbonModifiers, id,
            GetApplicationEventTarget(), 0, &newRef)
        if status == noErr {
            ref = newRef
        } else {
            NSLog("Eave: 快捷鍵註冊失敗 \(status)")
        }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), eaveHotkeyHandler, 1, &spec, nil, nil)
    }
}
