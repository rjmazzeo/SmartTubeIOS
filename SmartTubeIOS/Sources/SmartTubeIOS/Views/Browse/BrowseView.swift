import SmartTubeIOSCore
import SwiftUI

// MARK: - BrowseView
//
// Main home feed.  Mirrors the Android `BrowseFragment`.

public struct BrowseView: View {
    @Environment(BrowseViewModel.self) private var vm
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var settings
    @Environment(\.innerTubeAPI) private var api
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    @State private var shortsPresentation: ShortsPresentation?
    @State private var channelDestination: ChannelDestination?
    @State private var showSignIn = false
    @State private var showError = false
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init() {}

    public var body: some View {
        Group {
            if vm.isLoading && vm.videoGroups.isEmpty {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.videoGroups.isEmpty && !vm.isLoading {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle(vm.currentSection.title)
        .toolbar { sectionPicker }
        #if !os(iOS) && !os(macOS)
        .fullScreenCover(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .navigationDestination(item: $selectedPlaylist) { stub in
            PlaylistView(playlistId: stub.id, playlistTitle: stub.title, api: api)
        }
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        .alert("Error", isPresented: $showError, presenting: vm.error) { _ in
            Button("Retry") { vm.loadContent(refresh: true) }
            Button("Dismiss", role: .cancel) { vm.error = nil }
        } message: { err in
            Text(err.localizedDescription)
        }
        .onChange(of: vm.error == nil ? 0 : 1) { _, hasError in
            if hasError == 1 { showError = true }
        }
        #if !os(macOS)
        .fullScreenCover(item: $shortsPresentation) { target in
            ShortsPlayerView(videos: target.videos, startIndex: target.startIndex, api: api)
        }
        #endif
        .sheet(isPresented: $showSignIn) { SignInView() }
        .onAppear {
            vm.setSettingsProvider(settings)
            if vm.videoGroups.isEmpty { vm.loadContent() }
        }
        .refreshable { vm.loadContent(refresh: true) }
    }

    // MARK: - Subviews

    private var content: some View {
        let isShorts = vm.currentSection.type == .shorts
        let hideShorts = settings.settings.hideShorts
        let axis: Axis.Set = isShorts ? .vertical : .horizontal

        // Flatten all video groups into a single ordered list, filtering hidden shorts.
        // Non-Shorts chips show portrait cards in a horizontal shelf; the Shorts chip
        // shows them in a vertical scrolling layout.
        let allVideos: [Video] = vm.videoGroups
            .flatMap(\.videos)
            .filter { !hideShorts || !$0.isShort }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if vm.isAuthRequired && !auth.isSignedIn { guestBanner }
                ShortsRowSection(
                    videos: allVideos,
                    onSelect: { selectVideo($0, from: allVideos) },
                    accessibilityID: isShorts ? "shorts.section" : "browse.section",
                    loadMore: {
                        if let last = allVideos.last {
                            vm.loadMoreIfNeeded(lastVideo: last)
                        }
                    },
                    scrollAxis: axis
                )
                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
    }

    private func selectVideo(_ video: Video, from groupVideos: [Video]) {
        if vm.currentSection.type == .playlists {
            selectedPlaylist = video
        } else if video.isShort {
            let shorts = groupVideos.filter { $0.isShort }
            let idx = shorts.firstIndex(where: { $0.id == video.id }) ?? 0
            shortsPresentation = ShortsPresentation(videos: shorts, startIndex: idx)
        } else {
            #if os(iOS)
            playerRouter.open(video: video, api: api)
            #else
            selectedVideo = video
            #endif
        }
    }

    private var guestBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: AppSymbol.personCircle)
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in for your personal feed")
                    .font(.subheadline.weight(.semibold))
                Text("Showing popular videos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Sign In") { showSignIn = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        #if !os(tvOS)
        .background(.bar)
        #endif
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: vm.isAuthRequired ? AppSymbol.personCircleWarning : AppSymbol.tvPlay)
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            if vm.isAuthRequired && !auth.isSignedIn {
                Text("Sign in to see your feed")
                    .font(.title3)
                Text("Your home feed, subscriptions and history\nrequire a Google account.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Sign In") { showSignIn = true }
                    .buttonStyle(.borderedProminent)
            } else {
                Text("Nothing here yet")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Button("Refresh") { vm.loadContent(refresh: true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var sectionPicker: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(
                "Section",
                selection: Binding(
                    get: { vm.currentSection },
                    set: { vm.select(section: $0) }
                )
            ) {
                ForEach(vm.sections) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }
}

// MARK: - VideoGridSection

struct VideoGridSection: View {
    let videos: [Video]
    let onSelect: (Video) -> Void
    var loadMore: (() -> Void)? = nil
    /// Changing this forgets each row's last-focused card (explicit refresh or a
    /// settings change), so every row starts again from its first card.
    var focusResetID: Int = 0

    @Environment(SettingsStore.self) private var store
    #if !os(tvOS)
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    /// Rotated on every UIDevice orientation change so `.id(orientationToken)` forces
    /// SwiftUI to fully recreate the LazyVGrid, preventing hit-test/layout mismatches
    /// after rotation on iPad (GitHub issue #82 — wrong video tapped in landscape).
    @State private var orientationToken = UUID()
    #endif
    #if os(tvOS)
    /// Start index of the grid row that holds the focused card.
    @State private var focusedRowStart: Int?
    /// Last-focused card per row (keyed by row start index); kept here rather than in
    /// the row because the lazy stack discards rows that scroll out of view.
    @State private var rememberedCardIDs: [Int: Video.ID] = [:]

    /// Scroll-target ID for a grid row; typed so it can't collide with other IDs
    /// in the enclosing ScrollView.
    private struct GridRowID: Hashable {
        let startIndex: Int
    }
    #endif

    var body: some View {
        let compact = store.settings.compactThumbnails
        if compact {
            LazyVStack(spacing: 0) {
                ForEach(videos) { video in
                    #if os(tvOS)
                    VideoCardView(video: video, compact: true, onSelect: { onSelect(video) })
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .onAppear {
                            if video.id == videos.last?.id { loadMore?() }
                        }
                    #else

                    VideoCardView(video: video, compact: true)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .accessibilityValue(video.isShort ? "short" : "")
                        .onTapGesture { onSelect(video) }
                        .onAppear {
                            if video.id == videos.last?.id { loadMore?() }
                        }
                    #endif
                    Divider().padding(.horizontal)
                }
            }
            #if os(tvOS)
            .focusSection()
            #endif
        } else {
            #if os(tvOS)
            // LazyVGrid on tvOS causes the first row of grid items to appear
            // invisible — the focus engine cannot traverse cells that have not
            // been laid out yet. Use LazyVStack + HStack rows (4 per row) instead,
            // which is the same approach BrowseView.content already uses on tvOS.
            let columnCount = 4
            // Pinned-selection scrolling: when a card gains focus, its row is scrolled
            // to the top of the viewport, so the selection stays on the first visible
            // row and UP/DOWN moves the feed rather than the highlight.
            ScrollViewReader { proxy in
                // Row gap is applied as top padding on each row (spacing 0) so it is part
                // of the scroll target: a row scrolled to the top keeps that gap as headroom
                // for the focused card's 1.08× lift and glow instead of being clipped
                // (≈39pt at the focused row's 1.5× card size).
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(stride(from: 0, to: videos.count, by: columnCount)), id: \.self) { startIdx in
                        let rowVideos = Array(videos[startIdx..<min(startIdx + columnCount, videos.count)])
                        VideoGridRow(
                            videos: rowVideos,
                            columnCount: columnCount,
                            isFocusedRow: focusedRowStart == startIdx,
                            rememberedCardID: rememberedCardIDs[startIdx],
                            onSelect: onSelect,
                            onFocus: { video in
                                rememberedCardIDs[startIdx] = video.id
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    focusedRowStart = startIdx
                                }
                            }
                        )
                        .padding(.top, videoGridRowSpacing)
                        .id(GridRowID(startIndex: startIdx))
                        .onAppear {
                            if rowVideos.last?.id == videos.last?.id { loadMore?() }
                        }
                    }
                    // Trailing space so the last rows can also scroll up to the top.
                    Color.clear
                        .frame(height: 1)
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.6 }
                        .accessibilityHidden(true)
                }
                .onChange(of: focusedRowStart) { _, start in
                    guard let start else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(GridRowID(startIndex: start), anchor: .top)
                    }
                }
            }
            .onChange(of: focusResetID) { rememberedCardIDs = [:] }
            .padding(.horizontal, 0)
            .padding(.vertical, 8)
            #if os(tvOS)
            .focusSection()
            #endif
            #else
            LazyVGrid(
                columns: videoGridColumns(store.settings, landscape: isLandscapeLayout), spacing: videoGridRowSpacing
            ) {
                ForEach(videos) { video in
                    VideoCardView(video: video, compact: false)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .accessibilityValue(video.isShort ? "short" : "")
                        .onTapGesture { onSelect(video) }
                        .onAppear {
                            if video.id == videos.last?.id { loadMore?() }
                        }
                }
            }
            // Column count now follows isLandscapeLayout (set by a later layout pass than the
            // orientation notification, and also on iPad split-screen resizes), so reset the
            // grid's identity on that too — a column change without an identity reset is the
            // wrong-video-tapped-after-rotation bug (#82).
            .id("\(orientationToken)-\(isLandscapeLayout)")
            .padding(.horizontal)
            .padding(.vertical, 8)
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                orientationToken = UUID()
            }
            #endif
            #endif
        }
    }
}

#if os(tvOS)
// MARK: - VideoGridRow

/// One row of the tvOS feed grid. The focused row is wider than the screen: its cards
/// take 3/8 of the width (1.5× a normal 1/4 column) and the row slides sideways as focus
/// moves. Edge chevrons show when cards extend past either side of the screen.
///
/// The row positions its cards itself rather than in a horizontal `ScrollView`: the focus
/// engine scrolls a card in at the normal size, the row then enlarges, and programmatic
/// scrolls don't take effect afterwards, leaving the focused card off screen.
///
/// Moving UP/DOWN into the row focuses the card that was focused when the row was last
/// left (`rememberedCardID`), or the first card on a first visit.
private struct VideoGridRow: View {
    let videos: [Video]
    let columnCount: Int
    let isFocusedRow: Bool
    /// The card focused when focus last left this row; nil on a first visit.
    let rememberedCardID: Video.ID?
    let onSelect: (Video) -> Void
    /// Called with the card that gained focus.
    let onFocus: (Video) -> Void

    @FocusState private var focusedCardID: Video.ID?
    /// Index of the card at the row's leading edge.
    @State private var leadingIndex = 0
    /// Width of the row's container (the screen), which card widths derive from.
    @State private var rowWidth: CGFloat = 0

    private static let spacing = videoGridRowSpacing

    /// The row's videos with repeats dropped: `ForEach` and the focus bindings are keyed
    /// by video ID, and a feed can list the same video twice.
    private var cards: [Video] {
        var seen = Set<Video.ID>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    /// Columns the card layout divides the width into, and how many each card spans;
    /// matches `containerRelativeFrame(count:span:spacing:)` on the cards.
    private var layoutCount: Int { isFocusedRow ? columnCount * 2 : columnCount }
    private var layoutSpan: Int { isFocusedRow ? 3 : 1 }

    private var cardWidth: CGFloat {
        let column = (rowWidth - Self.spacing * CGFloat(layoutCount - 1)) / CGFloat(layoutCount)
        return column * CGFloat(layoutSpan) + Self.spacing * CGFloat(layoutSpan - 1)
    }

    /// Cards that fit entirely on screen at the current size.
    private var fullyVisibleCount: Int {
        guard rowWidth > 0 else { return columnCount }
        return max(1, Int((rowWidth + Self.spacing + 0.5) / (cardWidth + Self.spacing)))
    }

    private var contentWidth: CGFloat {
        CGFloat(cards.count) * (cardWidth + Self.spacing) - Self.spacing
    }

    /// How far the cards are shifted left; never past the point where the last card
    /// meets the trailing edge.
    private var offset: CGFloat {
        let maxOffset = max(0, contentWidth - rowWidth)
        return min(CGFloat(leadingIndex) * (cardWidth + Self.spacing), maxOffset)
    }

    private var overflow: RowOverflow {
        RowOverflow(leading: offset > 1, trailing: contentWidth - offset > rowWidth + 1)
    }

    /// Card that takes focus when focus enters the row: the remembered one while it is
    /// still in the row, else the first.
    private var entryCardID: Video.ID? {
        if let rememberedCardID, cards.contains(where: { $0.id == rememberedCardID }) {
            return rememberedCardID
        }
        return cards.first?.id
    }

    var body: some View {
        HStack(alignment: .top, spacing: Self.spacing) {
            ForEach(cards) { video in
                VideoCardView(
                    video: video,
                    compact: false,
                    onSelect: { onSelect(video) }
                )
                .focused($focusedCardID, equals: video.id)
                .containerRelativeFrame(
                    .horizontal,
                    count: layoutCount,
                    span: layoutSpan,
                    spacing: Self.spacing
                )
                .accessibilityIdentifier("video.card.\(video.id)")
            }
        }
        // Negative leading padding (layout, not a render offset) so the focus engine
        // sees the cards where they are drawn.
        .padding(.leading, -offset)
        .containerRelativeFrame(.horizontal, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            rowWidth = $0
        }
        // Entering the row (user navigation included) lands on `entryCardID` instead
        // of whichever card is geometrically nearest.
        .defaultFocus($focusedCardID, entryCardID, priority: .userInitiated)
        .focusSection()
        .overlay(alignment: .leading) { edgeChevron(edge: .leading, visible: overflow.leading) }
        .overlay(alignment: .trailing) { edgeChevron(edge: .trailing, visible: overflow.trailing) }
        .animation(.easeInOut(duration: 0.25), value: offset)
        // Keep the focused (remembered) card fully on screen as focus moves and as the
        // row enlarges or shrinks. A reset (nil) returns the row to its start.
        .onChange(of: rememberedCardID) { revealRememberedCard() }
        .onChange(of: isFocusedRow) { revealRememberedCard() }
        .onChange(of: rowWidth) { revealRememberedCard() }
        // Feeds reload under the row (cached then fresh order), moving the card.
        .onChange(of: cards.map(\.id)) { revealRememberedCard() }
        .onAppear { revealRememberedCard() }
        .onChange(of: focusedCardID) { old, new in cardFocusChanged(from: old, to: new) }
    }

    /// Reports focus moves to the list. `defaultFocus` is not always honored when focus
    /// comes in from another row (the focus engine sometimes picks the geometrically
    /// nearest card), so an entry on any other card is redirected to `entryCardID`
    /// before it is reported, keeping the remembered card intact.
    private func cardFocusChanged(from old: Video.ID?, to new: Video.ID?) {
        guard let new else { return }
        if old == nil, let entry = entryCardID, entry != new {
            focusedCardID = entry
            return
        }
        guard let video = cards.first(where: { $0.id == new }) else { return }
        onFocus(video)
    }

    /// Slides the row the least distance that puts the remembered card fully on screen.
    private func revealRememberedCard() {
        guard let rememberedCardID, let index = cards.firstIndex(where: { $0.id == rememberedCardID }) else {
            leadingIndex = 0
            return
        }
        if index < leadingIndex {
            leadingIndex = index
        } else if index >= leadingIndex + fullyVisibleCount {
            leadingIndex = index - fullyVisibleCount + 1
        }
    }

    /// Chevron at a screen edge, shown only on sides where a card is hidden. Extends
    /// into the horizontal safe area so it lines up with the focused row's cards, which
    /// draw past the inset edge the normal rows stop at.
    private func edgeChevron(edge: HorizontalEdge, visible: Bool) -> some View {
        let isLeading = edge == .leading
        return Image(systemName: isLeading ? AppSymbol.chevronLeft : AppSymbol.chevronRight)
            .font(.system(size: 80, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.7), radius: 8)
            .padding(.horizontal, 20)
            .ignoresSafeArea(edges: .horizontal)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct RowOverflow: Equatable {
    var leading = false
    var trailing = false
}
#endif

// MARK: - VideoShelfList

/// One labeled shelf in a `VideoShelfList`.
struct VideoShelf: Identifiable {
    let id: String
    let title: String?
    let videos: [Video]
    /// Called when focus nears the end of this shelf, to load more of it sideways.
    var loadMore: (() -> Void)? = nil
}

/// Vertical list of labeled shelves, one horizontal row each. On tvOS the rows behave
/// like the feed grid's: the focused shelf scrolls to the top and enlarges its cards.
struct VideoShelfList: View {
    let shelves: [VideoShelf]
    let onSelect: (Video, [Video]) -> Void
    /// Called when the last shelf appears, to load more shelves below.
    var loadMore: (() -> Void)? = nil
    /// Changing this forgets each shelf's last-focused card (explicit refresh or a
    /// settings change), so every shelf starts again from its first card.
    var focusResetID: Int = 0

    #if os(tvOS)
    @State private var focusedShelfID: String?
    /// Last-focused card per shelf; kept here rather than in the row because the lazy
    /// stack discards rows that scroll out of view.
    @State private var rememberedCardIDs: [VideoShelf.ID: Video.ID] = [:]
    /// Cards from the end of a shelf at which focusing one pages that shelf.
    private static let pagingLookahead = 2
    #endif

    var body: some View {
        #if os(tvOS)
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shelves) { shelf in
                    VStack(alignment: .leading, spacing: 0) {
                        shelfTitle(shelf.title)
                        VideoGridRow(
                            videos: shelf.videos,
                            columnCount: 4,
                            isFocusedRow: focusedShelfID == shelf.id,
                            rememberedCardID: rememberedCardIDs[shelf.id],
                            onSelect: { onSelect($0, shelf.videos) },
                            onFocus: { video in
                                rememberedCardIDs[shelf.id] = video.id
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    focusedShelfID = shelf.id
                                }
                                let tail = shelf.videos.suffix(Self.pagingLookahead)
                                if tail.contains(where: { $0.id == video.id }) { shelf.loadMore?() }
                            }
                        )
                    }
                    .padding(.top, videoGridRowSpacing)
                    .id(shelf.id)
                    .onAppear {
                        if shelf.id == shelves.last?.id { loadMore?() }
                    }
                }
                // Trailing space so the last shelves can also scroll up to the top.
                Color.clear
                    .frame(height: 1)
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.6 }
                    .accessibilityHidden(true)
            }
            .onChange(of: focusedShelfID) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        }
        .padding(.vertical, 8)
        .focusSection()
        .onChange(of: focusResetID) { rememberedCardIDs = [:] }
        #else
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(shelves) { shelf in
                shelfTitle(shelf.title)
                VideoRowSection(videos: shelf.videos, onSelect: { onSelect($0, shelf.videos) })
                    .onAppear {
                        if shelf.id == shelves.last?.id { loadMore?() }
                    }
            }
        }
        #endif
    }

    @ViewBuilder
    private func shelfTitle(_ title: String?) -> some View {
        if let title, !title.isEmpty {
            Text(title)
                .font(.headline)
                .padding(.horizontal)
                .padding(.top, 16)
                .padding(.bottom, 4)
        }
    }
}

// MARK: - VideoRowSection

/// Horizontal scrolling shelf row — used for home feed shelves (layout == .row).
struct VideoRowSection: View {
    let videos: [Video]
    let onSelect: (Video) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: videoGridRowSpacing) {
                ForEach(videos) { video in
                    #if os(tvOS)
                    VideoCardView(video: video, compact: false, onSelect: { onSelect(video) })
                        .frame(width: 360)
                        .accessibilityIdentifier("video.card.\(video.id)")
                    #else
                    VideoCardView(video: video, compact: false)
                        .frame(width: 220)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .onTapGesture { onSelect(video) }
                    #endif
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}
