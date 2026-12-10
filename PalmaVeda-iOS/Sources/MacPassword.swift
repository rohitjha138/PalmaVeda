import LocalAuthentication
import Security
import SharedKit
import SwiftUI

/// The Mac's login password. Kept only on this device; iOS hands it over only after Face ID, Touch ID or the passcode.
enum MacPassword {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.github.rohitjha138.palmaveda",
        kSecAttrAccount as String: "macPassword",
    ]

    /// Checks without prompting.
    static var isSaved: Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = item
        query[kSecUseAuthenticationContext as String] = context
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    static func save(_ password: String) {
        delete()
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .userPresence, nil) else { return }
        var query = item
        query[kSecValueData as String] = Data(password.utf8)
        query[kSecAttrAccessControl as String] = access
        SecItemAdd(query as CFDictionary, nil)
    }

    /// Shows Face ID / Touch ID. Nil if cancelled or not saved.
    static func load(_ reason: String) async -> String? {
        await Task.detached {
            let context = LAContext()
            context.localizedReason = reason
            var query = item
            query[kSecReturnData as String] = true
            query[kSecUseAuthenticationContext as String] = context
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        }.value
    }

    static func delete() { SecItemDelete(item as CFDictionary) }
}

/// Unlocks a locked Mac from here: Face ID, then the saved password is typed at the Mac's lock screen.
struct UnlockMacButton: View {
    let connection: ConnectionManager
    @State private var asking = false
    @State private var password = ""

    var body: some View {
        Button { Task { await unlock() } } label: { Label("Unlock Mac", systemImage: "lock.open.fill") }
            .buttonStyle(.borderedProminent)
            .contextMenu {
                Button("Change saved Mac password") { MacPassword.delete(); asking = true }
            }
            .alert("Your Mac’s login password", isPresented: $asking) {
                SecureField("Mac password", text: $password)
                Button("Save and Unlock") {
                    let typed = password
                    password = ""
                    guard !typed.isEmpty else { return }
                    MacPassword.save(typed)
                    connection.send(.unlock(password: typed))
                }
                Button("Cancel", role: .cancel) { password = "" }
            } message: {
                Text("Saved only on this device and used only after Face ID or Touch ID. It goes only to your Mac, end-to-end encrypted.")
            }
    }

    private func unlock() async {
        guard MacPassword.isSaved else { return asking = true }
        if let saved = await MacPassword.load("Unlock your Mac") { connection.send(.unlock(password: saved)) }
    }
}
