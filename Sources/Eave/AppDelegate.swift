import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: ReminderStore?
    private var notes: NotesStore?
    private var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = ReminderStore()
        let notes = NotesStore()
        let notch = NotchController(store: store, notes: notes)
        self.store = store
        self.notes = notes
        self.notch = notch
        notch.show()
        store.start()
    }
}
