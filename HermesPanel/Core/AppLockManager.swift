import Foundation
import LocalAuthentication

/// Biometric / device-passcode App Lock manager (C-10).
/// Covers the app immediately when leaving `.active` so App Switcher snapshots never expose chat text,
/// and requires authentication to enable, unlock, or disable.
@MainActor
final class AppLockManager: ObservableObject {
    static let shared = AppLockManager()

    private static let enabledKey = "hermes.applock.enabled"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var isLocked: Bool = false
    @Published private(set) var privacyShieldVisible: Bool = false
    @Published private(set) var authError: String?
    @Published private(set) var authenticating = false

    private var failedAttempts = 0

    init() {
        let saved = UserDefaults.standard.bool(forKey: Self.enabledKey)
        self.isEnabled = saved
        self.isLocked = saved && !AppStore.isDemoMode
    }

    /// True if the device supports biometrics or device passcode authentication.
    var canUseAppLock: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            || context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    var biometricLabel: String {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "设备密码"
        }
    }

    func handleScenePhase(_ phase: String) {
        guard isEnabled, !AppStore.isDemoMode else {
            privacyShieldVisible = false
            isLocked = false
            return
        }
        switch phase {
        case "background", "inactive":
            privacyShieldVisible = true
            isLocked = true
        case "active":
            privacyShieldVisible = false
            if isLocked {
                Task { await unlock() }
            }
        default:
            break
        }
    }

    func setEnabled(_ target: Bool) async -> Bool {
        guard canUseAppLock else {
            authError = "当前设备未启用生物识别或锁屏密码"
            return false
        }
        let reason = target ? "验证身份以开启应用锁" : "验证身份以关闭应用锁"
        let ok = await evaluate(reason: reason, forcePasscodeFallback: false)
        guard ok else { return false }
        isEnabled = target
        UserDefaults.standard.set(target, forKey: Self.enabledKey)
        if !target {
            isLocked = false
            privacyShieldVisible = false
        }
        failedAttempts = 0
        authError = nil
        return true
    }

    func unlock() async {
        guard isEnabled, isLocked, !authenticating else { return }
        let usePasscode = failedAttempts >= 3
        let ok = await evaluate(reason: "解锁 Hermes Panel", forcePasscodeFallback: usePasscode)
        if ok {
            isLocked = false
            privacyShieldVisible = false
            failedAttempts = 0
            authError = nil
        } else {
            failedAttempts += 1
        }
    }

    private func evaluate(reason: String, forcePasscodeFallback: Bool) async -> Bool {
        guard !authenticating else { return false }
        authenticating = true
        authError = nil
        defer { authenticating = false }

        let context = LAContext()
        var err: NSError?
        let policy: LAPolicy
        if !forcePasscodeFallback && context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) {
            policy = .deviceOwnerAuthenticationWithBiometrics
        } else if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            policy = .deviceOwnerAuthentication
        } else {
            authError = "设备不支持本地身份验证"
            return false
        }

        do {
            return try await context.evaluatePolicy(policy, localizedReason: reason)
        } catch {
            authError = "验证未通过，请重试"
            return false
        }
    }
}
