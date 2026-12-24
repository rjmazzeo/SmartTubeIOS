import SmartTubeIOSCore
import SwiftUI

// MARK: - AccountSwitcherView
//
// Every saved Google account, each with its channels (primary + Brand Accounts). Choosing a
// row switches account and/or channel. Replaces the former single-account channel picker.
//
// Only the active account's channels are known (accounts_list needs that account's token),
// so other accounts show a single row that switches to them and their last-used channel.
// Adding and switching accounts is tvOS-only for now (`AuthService.supportsMultipleAccounts`).

struct AccountSwitcherView: View {
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var confirmSignOutAll = false
    @State private var isLoadingChannels = false

    var body: some View {
        List {
            ForEach(auth.accounts) { account in
                Section {
                    if account.id == auth.activeProfile {
                        activeAccountRows
                    } else {
                        inactiveAccountRow(account)
                    }
                } header: {
                    Text(account.name.isEmpty ? String(localized: "Google Account", bundle: .module) : account.name)
                }
            }
            if auth.accounts.isEmpty, auth.isSignedIn {
                // Not migrated yet (e.g. offline at launch): the single legacy account.
                Section { activeAccountRows }
            }
            actionsSection
        }
        .navigationTitle("Accounts")
        .sheet(isPresented: $showSignIn) { SignInView() }
        .confirmationDialog(
            "Sign out of all accounts?", isPresented: $confirmSignOutAll, titleVisibility: .visible
        ) {
            Button("Sign Out of All Accounts", role: .destructive) {
                Task { await auth.signOutAllAccounts() }
            }
        }
        .task(id: auth.activeProfile) {
            isLoadingChannels = true
            await auth.loadChannelsIfNeeded()
            isLoadingChannels = false
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private var activeAccountRows: some View {
        if auth.channels.isEmpty {
            HStack(spacing: 12) {
                AccountAvatarView(url: auth.accountAvatarURL, size: rowAvatarSize)
                Text(auth.accountName ?? "")
                Spacer()
                if isLoadingChannels { ProgressView() } else { checkmark }
            }
        } else {
            ForEach(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
                Button {
                    auth.selectChannel(channel)
                } label: {
                    row(
                        name: channel.name, avatarURL: channel.avatarURL,
                        subtitle: channel.isPrimary ? String(localized: "Primary channel", bundle: .module) : nil,
                        isSelected: channel.pageId == auth.activePageId)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("accounts.channel.\(channel.pageId ?? "primary")")
            }
        }
    }

    @ViewBuilder
    private func inactiveAccountRow(_ account: SavedAccount) -> some View {
        if AuthService.supportsMultipleAccounts {
            Button {
                Task { await auth.switchTo(account: account.id) }
            } label: {
                row(
                    name: account.name, avatarURL: account.avatarURL,
                    subtitle: String(localized: "Switch to this account", bundle: .module), isSelected: false)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("accounts.switch.\(account.id.rawValue)")
        }
    }

    private var actionsSection: some View {
        Section {
            if AuthService.supportsMultipleAccounts || !auth.isSignedIn {
                Button {
                    showSignIn = true
                } label: {
                    Label(
                        auth.isSignedIn ? "Add Account" : "Sign in with Google",
                        systemImage: AppSymbol.personAdd)
                }
                .accessibilityIdentifier("accounts.addAccount")
            }
            if auth.isSignedIn {
                Button(role: .destructive) {
                    Task { await auth.signOutCurrentAccount() }
                } label: {
                    Label(signOutTitle, systemImage: AppSymbol.signOut)
                }
                .accessibilityIdentifier("accounts.signOut")
            }
            if auth.accounts.count > 1 {
                Button("Sign Out of All Accounts", role: .destructive) { confirmSignOutAll = true }
                    .accessibilityIdentifier("accounts.signOutAll")
            }
        }
    }

    private var signOutTitle: String {
        let name = auth.accounts.first { $0.id == auth.activeProfile }?.name ?? ""
        return name.isEmpty
            ? String(localized: "Sign Out", bundle: .module)
            : String(localized: "Sign Out of \(name)", bundle: .module)
    }

    private func row(name: String, avatarURL: URL?, subtitle: String?, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            AccountAvatarView(url: avatarURL, size: rowAvatarSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isSelected { checkmark }
        }
        .contentShape(Rectangle())
    }

    private var checkmark: some View {
        Image(systemName: AppSymbol.checkmark).foregroundStyle(Color.accentColor)
    }

    private var rowAvatarSize: CGFloat {
        #if os(tvOS)
        64
        #else
        40
        #endif
    }
}
