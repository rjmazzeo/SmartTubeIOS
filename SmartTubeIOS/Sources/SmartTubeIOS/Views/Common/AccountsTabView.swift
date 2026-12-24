import SmartTubeIOSCore
import SwiftUI

#if os(tvOS)
import UIKit

// MARK: - AccountsTabView  (tvOS)
//
// The account tab at the end of the top bar: the launch picker's tiles (switch or add an
// account), then the active account's channels (primary + Brand Accounts), then sign-out.
// Replaces the Settings › Accounts & Channels list on tvOS.

struct AccountsTabView: View {
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var confirmSignOutAll = false

    var body: some View {
        ScrollView {
            VStack(spacing: 50) {
                Text(auth.isSignedIn ? "Who's watching?" : "Sign in to YouTube")
                    .font(.title)
                    .fontWeight(.semibold)
                AccountTilesRow(showSignIn: $showSignIn, marksActiveAccount: true) {}
                if auth.channels.count > 1 { channelsSection }
                if auth.isSignedIn { actions }
            }
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("accounts")
        .fullScreenCover(isPresented: $showSignIn) { SignInView() }
        .confirmationDialog(
            "Sign out of all accounts?", isPresented: $confirmSignOutAll, titleVisibility: .visible
        ) {
            Button("Sign Out of All Accounts", role: .destructive) {
                Task { await auth.signOutAllAccounts() }
            }
        }
        .onChange(of: auth.activeProfile) { _, _ in showSignIn = false }
        .task(id: auth.activeProfile) { await auth.loadChannelsIfNeeded() }
    }

    // MARK: - Channels

    private var channelsSection: some View {
        VStack(spacing: 24) {
            Text("Channels")
                .font(.headline)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 40) {
                    ForEach(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
                        ProfileTile(
                            name: channel.name,
                            subtitle: channel.isPrimary ? String(localized: "Primary channel", bundle: .module) : nil,
                            avatarURL: channel.avatarURL, symbol: nil,
                            isSelected: channel.pageId == auth.activePageId, size: 140
                        ) {
                            auth.selectChannel(channel)
                        }
                        .accessibilityIdentifier("accounts.channel.\(channel.pageId ?? "primary")")
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    // MARK: - Sign-out

    private var actions: some View {
        HStack(spacing: 40) {
            Button(role: .destructive) {
                Task { await auth.signOutCurrentAccount() }
            } label: {
                Label(signOutTitle, systemImage: AppSymbol.signOut)
            }
            .accessibilityIdentifier("accounts.signOut")
            if auth.accounts.count > 1 {
                Button("Sign Out of All Accounts", role: .destructive) { confirmSignOutAll = true }
                    .accessibilityIdentifier("accounts.signOutAll")
            }
        }
        .focusSection()
    }

    private var signOutTitle: String {
        let name = auth.accounts.first { $0.id == auth.activeProfile }?.name ?? ""
        return name.isEmpty
            ? String(localized: "Sign Out", bundle: .module)
            : String(localized: "Sign Out of \(name)", bundle: .module)
    }
}

// MARK: - AccountTabLabel  (tvOS)

/// The account tab's item in the top bar: the active account's picture and name, or a
/// person symbol and "Sign In" when signed out. Tab bar items take only an `Image`, so the
/// picture is downloaded and cropped round here instead of using `AsyncImage`.
struct AccountTabLabel: View {
    @Environment(AuthService.self) private var auth
    @State private var avatar: UIImage?

    var body: some View {
        Label {
            Text(auth.isSignedIn ? (auth.accountName ?? String(localized: "Account", bundle: .module)) : "Sign In")
        } icon: {
            if let avatar {
                Image(uiImage: avatar).renderingMode(.original)
            } else {
                Image(systemName: AppSymbol.personCircle)
            }
        }
        .task(id: auth.accountAvatarURL) {
            avatar = nil
            guard let url = auth.accountAvatarURL,
                let (data, _) = try? await URLSession.shared.data(from: url),
                let image = UIImage(data: data)
            else { return }
            avatar = Self.round(image, diameter: 48)
        }
    }

    private static func round(_ image: UIImage, diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).addClip()
            // Fill the circle, cropping the longer side.
            let scale = max(diameter / image.size.width, diameter / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(
                in: CGRect(
                    x: (diameter - drawn.width) / 2, y: (diameter - drawn.height) / 2,
                    width: drawn.width, height: drawn.height))
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

#endif
