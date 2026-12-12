import Foundation

/// Volatile, per-user bypass channel. Only sample this when building pluginState.
final class GlobalBypass {
    private let name: String
    private var token: Int32 = -1

    init(name: String, changed: @escaping () -> Void) {
        self.name = name
        if notify_register_dispatch(name, &token, .main, { _ in changed() }) != NOTIFY_STATUS_OK {
            token = -1
        }
    }

    deinit {
        if token >= 0 { notify_cancel(token) }
    }

    var enabled: Bool {
        var value: UInt64 = 0
        return token >= 0 && notify_get_state(token, &value) == NOTIFY_STATUS_OK && value == 1
    }

    func toggle() -> Bool { set(!enabled) }

    func set(_ enabled: Bool) -> Bool {
        guard token >= 0, notify_set_state(token, enabled ? 1 : 0) == NOTIFY_STATUS_OK else { return false }
        // Reposting the same command also retries refresh on live instances.
        return notify_post(name) == NOTIFY_STATUS_OK
    }
}
