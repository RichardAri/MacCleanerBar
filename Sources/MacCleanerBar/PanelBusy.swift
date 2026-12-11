import Foundation

/// Counts the long tasks of the panel: measuring, confirming and cleaning.
///
/// The menu bar panel closes on the first click outside it, which would cut a
/// scan or a cleanup in the middle. While a task runs, the app keeps the panel
/// open itself.
enum PanelBusy {
    private static var count = 0

    /// Called on the main thread with true when the first task starts and
    /// false when the last one ends.
    static var onChange: ((Bool) -> Void)?

    static var isBusy: Bool { count > 0 }

    static func begin() {
        count += 1
        if count == 1 { onChange?(true) }
    }

    static func end() {
        guard count > 0 else { return }
        count -= 1
        if count == 0 { onChange?(false) }
    }
}
