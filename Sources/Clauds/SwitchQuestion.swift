import AppKit

/// One question of the safe switch: a title, a text, and buttons.
struct SwitchQuestion: Equatable {
    enum Choice { case confirm, always, saveAndSwitch, switchNow, switchIfReady, keepWaiting, cancel }

    struct Button: Equatable {
        var title: String
        var choice: Choice
        var isDestructive = false
    }

    var title: String
    var message: String
    /// The first button is the default one (Return). But NSAlert gives Escape, and not Return, to a button
    /// named "Cancel": with "Cancel" first, Escape works and Return does nothing.
    var buttons: [Button]
}

/// Shows a question in a window that is not modal. `runModal` in a Task stops the main queue: then no
/// check goes on, and the question cannot close by itself.
@MainActor
final class QuestionWindow: NSObject {
    let alert = NSAlert()
    /// The question on the screen, so that the panel can bring it to the front.
    private(set) static weak var onScreen: QuestionWindow?
    static var isOpen: Bool { onScreen != nil }
    private var question: SwitchQuestion
    private let answer: (SwitchQuestion.Choice) -> Void

    init(_ question: SwitchQuestion, answer: @escaping (SwitchQuestion.Choice) -> Void) {
        self.question = question
        self.answer = answer
        super.init()
        alert.messageText = question.title
        alert.informativeText = question.message
        for (index, item) in question.buttons.enumerated() {
            let button = alert.addButton(withTitle: item.title)
            button.tag = index
            button.target = self
            button.action = #selector(press)
            // Escape also for "Not Now". NSAlert gives it only to a button named "Cancel".
            if item.choice == .cancel, index > 0 { button.keyEquivalent = "\u{1b}" }
        }
    }

    /// A window that the panel can bring to the front until it closes. It is not on the screen yet.
    static func open(_ question: SwitchQuestion, answer: @escaping (SwitchQuestion.Choice) -> Void) -> QuestionWindow {
        let window = QuestionWindow(question, answer: answer)
        onScreen = window
        return window
    }

    /// What it returns also keeps the window in memory, so keep it.
    static func show(_ question: SwitchQuestion, afterClick: Bool,
                     answer: @escaping (SwitchQuestion.Choice) -> Void) -> SafeSwitch.Shown {
        let window = open(question, answer: answer)
        window.present(afterClick: afterClick)
        return SafeSwitch.Shown(change: { window.change($0) }, close: { window.close() })
    }

    private func present(afterClick: Bool) {
        layOut()
        // Stays in sight also when an other app is in front.
        alert.window.level = .floating
        alert.window.hidesOnDeactivate = false
        alert.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        alert.window.center()
        if afterClick {
            NSApp.activate(ignoringOtherApps: true)
            alert.window.makeKeyAndOrderFront(nil)
        } else {
            // It must not take the keyboard: a Return that is meant for a different app presses nothing here.
            alert.window.orderFrontRegardless()
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: question.title, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    /// New title and text in the same window. The buttons stay.
    func change(_ question: SwitchQuestion) {
        self.question = question
        alert.messageText = question.title
        alert.informativeText = question.message
        layOut()
    }

    /// A destructive button gets only the red title: with `hasDestructiveAction`, the first click on it in a
    /// window that is not active does nothing. The layout of the alert sets the title new, so this comes after it.
    func layOut() {
        alert.layout()
        for (button, item) in zip(alert.buttons, question.buttons) where item.isDestructive {
            let title = NSMutableAttributedString(attributedString: button.attributedTitle)
            title.addAttribute(.foregroundColor, value: NSColor.systemRed, range: NSRange(location: 0, length: title.length))
            button.attributedTitle = title
        }
    }

    func close() {
        if Self.onScreen === self { Self.onScreen = nil }
        alert.window.orderOut(nil)
    }

    /// "Show" in the panel: the open question comes to the front and takes the keyboard.
    static func bringToFront() {
        guard let onScreen else { return }
        NSApp.activate(ignoringOtherApps: true)
        onScreen.alert.window.makeKeyAndOrderFront(nil)
    }

    @objc private func press(_ sender: NSButton) {
        // The answer closes the window, and with that the last other reference to this object.
        withExtendedLifetime(self) {
            guard question.buttons.indices.contains(sender.tag) else { return }
            answer(question.buttons[sender.tag].choice)
        }
    }
}
