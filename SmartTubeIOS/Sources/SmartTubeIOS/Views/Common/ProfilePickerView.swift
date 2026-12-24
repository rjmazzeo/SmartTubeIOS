import SmartTubeIOSCore
import SwiftUI

#if os(tvOS)

// MARK: - ProfilePickerView  (tvOS)
//
// "Who's watching?" — shown full screen at launch when two or more accounts are saved.
// The account used last has initial focus, so pressing Select resumes it.

struct ProfilePickerView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var showSignIn = false
    @FocusState private var focusedTile: String?

    private static let addTile = "add"

    var body: some View {
        VStack(spacing: 60) {
            Text("Who's watching?")
                .font(.title)
                .fontWeight(.semibold)
            // Centered when the tiles fit; scrolls when there are more accounts than fit.
            GeometryReader { geometry in
                ScrollView(.horizontal) {
                    tiles
                        .frame(minWidth: geometry.size.width)
                }
                .scrollClipDisabled()
            }
            .frame(height: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .defaultFocus($focusedTile, auth.activeProfile.rawValue)
        .accessibilityIdentifier("profilePicker")
        .fullScreenCover(isPresented: $showSignIn) { SignInView() }
        // Any account becoming active (picked, or newly added) means the picker's job is done.
        .onChange(of: auth.activeProfile) { _, _ in
            showSignIn = false
            dismiss()
        }
    }

    private var tiles: some View {
        HStack(spacing: 48) {
            ForEach(auth.accounts) { account in
                tile(name: account.name, avatarURL: account.avatarURL, symbol: nil) {
                    if account.id == auth.activeProfile {
                        dismiss()
                    } else {
                        Task { await auth.switchTo(account: account.id) }
                    }
                }
                .focused($focusedTile, equals: account.id.rawValue)
                .accessibilityIdentifier("profilePicker.account.\(account.id.rawValue)")
            }
            tile(name: String(localized: "Add Account", bundle: .module), avatarURL: nil, symbol: AppSymbol.personAdd) {
                showSignIn = true
            }
            .focused($focusedTile, equals: Self.addTile)
            .accessibilityIdentifier("profilePicker.addAccount")
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 40)
    }

    private func tile(name: String, avatarURL: URL?, symbol: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 20) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 90))
                        .frame(width: 200, height: 200)
                } else {
                    AccountAvatarView(url: avatarURL, size: 200)
                }
                Text(name)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(width: 240)
            }
            .padding(24)
        }
        .buttonStyle(.card)
    }
}

#endif

// MARK: - Launch decision

/// Whether the tvOS "Who's watching?" picker appears once the saved accounts load at launch.
/// Platform-neutral so it can be unit-tested.
enum ProfilePickerLaunchPolicy {
    /// UI tests opt in with `--uitesting-profile-picker`, so other suites aren't interrupted.
    static func shouldShow(accountCount: Int, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        guard accountCount >= 2 else { return false }
        let isUITesting = arguments.contains { $0.hasPrefix("--uitesting") }
        return !isUITesting || arguments.contains("--uitesting-profile-picker")
    }
}
