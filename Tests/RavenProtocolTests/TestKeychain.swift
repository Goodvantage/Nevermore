import Foundation
import Security
import Testing

/// Whether this test process can write Keychain items, which every test that
/// persists tokens (directly or through a refresh) needs.
///
/// The forge's Mac runners run jobs as system LaunchDaemons, where no per-job
/// default keychain can be set. Writing to the runner user's locked login
/// keychain asks for an unlock that nobody can answer, so keychain user
/// interaction is turned off first: the write then fails with
/// `errSecInteractionNotAllowed` instead of waiting forever. Where the default
/// is the System keychain, the write fails with `errSecWrPerm` (-61), or with
/// `errSecAuthFailed` once interaction is off. Unsigned test runners can also
/// be refused outright. Those tests are skipped there with
/// `unavailableReason` instead of passing vacuously; they still run on a
/// developer's Mac. Any other failure counts as writable, so the test runs
/// and reports the real error.
enum TestKeychain {
    private static let deniedStatuses: Set<OSStatus> = [errSecWrPerm, errSecInteractionNotAllowed, errSecAuthFailed, errSecMissingEntitlement]

    static let isWritable: Bool = {
        // Deprecated with the rest of the SecKeychain API, yet still the only
        // control over the file-based keychain's unlock prompt that SecItem
        // writes go through on macOS. It applies to the whole test process,
        // which must never wait for keychain UI.
        SecKeychainSetUserInteractionAllowed(false)
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Nevermore.tests.keychain-probe",
            kSecAttrAccount as String: UUID().uuidString,
        ]
        var item = probe
        item[kSecValueData as String] = Data()
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess { SecItemDelete(probe as CFDictionary) }
        return !deniedStatuses.contains(status)
    }()

    static let unavailableReason: Comment = "Needs a writable default keychain; a LaunchDaemon CI runner has none"
}
