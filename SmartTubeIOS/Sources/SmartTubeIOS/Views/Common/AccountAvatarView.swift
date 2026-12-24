import SwiftUI

// MARK: - AccountAvatarView
//
// Round account/channel picture with a person placeholder while loading or when missing.

struct AccountAvatarView: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Circle().fill(Color.secondary.opacity(0.3))
                    .overlay(
                        Image(systemName: AppSymbol.personFill)
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(.secondary))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
