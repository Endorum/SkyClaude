import Foundation

public enum Signals {
    /// Lets a `DispatchSource` signal source handle `number` without the default action killing the process.
    /// Deliberately not `SIG_IGN`: an ignored disposition is inherited by every child process across `exec` (a
    /// child could then never be ended with that signal), whereas a handler is reset to the default in children.
    public static func handleWithoutIgnoring(_ number: Int32) {
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { _ in }
        sigemptyset(&action.sa_mask)
        action.sa_flags = SA_RESTART
        sigaction(number, &action, nil)
    }

    /// True when `number` is currently ignored by this process.
    public static func isIgnored(_ number: Int32) -> Bool {
        var current = sigaction()
        sigaction(number, nil, &current)
        return unsafeBitCast(current.__sigaction_u.__sa_handler, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self)
    }
}
