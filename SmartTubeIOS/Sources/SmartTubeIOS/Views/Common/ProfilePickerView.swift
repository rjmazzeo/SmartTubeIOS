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

    var body: some View {
        VStack(spacing: 60) {
            Text("Who's watching?")
                .font(.title)
                .fontWeight(.semibold)
            AccountTilesRow(showSignIn: $showSignIn, marksActiveAccount: false) { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityIdentifier("profilePicker")
        .fullScreenCover(isPresented: $showSignIn) { SignInView() }
        // Any account becoming active (picked, or newly added) means the picker's job is done.
        .onChange(of: auth.activeProfile) { _, _ in
            showSignIn = false
            dismiss()
        }
    }
}

// MARK: - AccountTilesRow  (tvOS)
//
// One tile per saved account plus "Add Account", shared by the launch picker and the
// account tab. Choosing another account switches to it; choosing the active one calls
// `onChooseActive`.

struct AccountTilesRow: View {
    @Environment(AuthService.self) private var auth
    @Binding var showSignIn: Bool
    /// The account tab marks the active account; the launch picker doesn't, as it's asking.
    let marksActiveAccount: Bool
    let onChooseActive: () -> Void
    @FocusState private var focusedTile: String?

    private static let addTile = "add"

    var body: some View {
        // Centered when the tiles fit; scrolls when there are more accounts than fit.
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                tiles
                    .frame(minWidth: geometry.size.width)
            }
            .scrollClipDisabled()
        }
        .frame(height: 420)
        .defaultFocus($focusedTile, auth.activeProfile.rawValue)
    }

    private var tiles: some View {
        HStack(spacing: 48) {
            ForEach(auth.accounts) { account in
                let isActive = account.id == auth.activeProfile
                ProfileTile(
                    name: account.name, subtitle: subtitle(for: account, isActive: isActive),
                    avatarURL: account.avatarURL, symbol: nil, isSelected: marksActiveAccount && isActive
                ) {
                    if isActive {
                        onChooseActive()
                    } else {
                        Task { await auth.switchTo(account: account.id) }
                    }
                }
                .focused($focusedTile, equals: account.id.rawValue)
                .accessibilityIdentifier("profilePicker.account.\(account.id.rawValue)")
            }
            ProfileTile(
                name: String(localized: "Add Account", bundle: .module), subtitle: nil,
                avatarURL: nil, symbol: AppSymbol.personAdd, isSelected: false
            ) {
                showSignIn = true
            }
            .focused($focusedTile, equals: Self.addTile)
            .accessibilityIdentifier("profilePicker.addAccount")
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 40)
    }

    private func subtitle(for account: SavedAccount, isActive: Bool) -> String? {
        if account.kind.isChild { return String(localized: "Child account", bundle: .module) }
        return marksActiveAccount && isActive ? String(localized: "Watching", bundle: .module) : nil
    }
}

// MARK: - ProfileTile  (tvOS)

/// A card with a round picture (or symbol) and a name, in the launch picker's style.
struct ProfileTile: View {
    let name: String
    let subtitle: String?
    let avatarURL: URL?
    let symbol: String?
    let isSelected: Bool
    var size: CGFloat = 200
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 20) {
                Group {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.45))
                            .frame(width: size, height: size)
                    } else {
                        AccountAvatarView(url: avatarURL, size: size)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: AppSymbol.checkmarkCircleFill)
                            .font(.system(size: size * 0.22))
                            .symbolRenderingMode(.multicolor)
                            .accessibilityHidden(true)
                    }
                }
                VStack(spacing: 4) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(subtitle ?? " ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: size + 40)
            }
            .padding(24)
        }
        .buttonStyle(.card)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
