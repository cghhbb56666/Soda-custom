import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct SearchView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var artists: [ArtistHit] = []
    @State private var albums: [AlbumHit] = []
    @State private var playlists: [PlaylistHit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var generation = 0
    @State private var tab = 0
    @State private var searchedKeyword = ""
    @State private var platformPages: [String: Int] = [:]
    @State private var hasMore = false
    @State private var loadingMore = false
    @State private var loadMoreStalled = false
    @State private var failedPlatforms: [String] = []
    @State private var failureSummary: String?
    @State private var metaFailed = false
    @State private var debounceTask: Task<Void, Never>?
    @State private var searchTasks: [Task<Void, Never>] = []
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var hotWordsTask: Task<Void, Never>?
    @State private var history: [String] = UserDefaults.standard.stringArray(forKey: "soda.searchHistory") ?? []
    @State private var hotWords: [String] = []
    @State private var hotLoaded = false
    // Result cards already draw their own chevron inside the card.
    // A NavigationLink in a List adds a second system disclosure
    // chevron outside the card, so rows are Buttons that set one
    // route and a single navigationDestination pushes it.
    private enum SearchRoute {
        case artist(ArtistHit), album(AlbumHit), playlist(PlaylistHit)
    }
    @State private var route: SearchRoute?
    /// Screenshot fixture: seeded results, no network load runs.
    private var isFixture = false
    init(fixtureKeyword: String? = nil, fixtureResults: [Song] = [],
         fixtureArtists: [ArtistHit] = [], fixtureAlbums: [AlbumHit] = [],
         fixturePlaylists: [PlaylistHit] = [], fixtureHotWords: [String] = []) {
        guard let fixtureKeyword else { return }
        isFixture = true
        _keyword = State(initialValue: fixtureKeyword)
        _searchedKeyword = State(initialValue: fixtureKeyword)
        _results = State(initialValue: fixtureResults)
        _artists = State(initialValue: fixtureArtists)
        _albums = State(initialValue: fixtureAlbums)
        _playlists = State(initialValue: fixturePlaylists)
        _searched = State(initialValue: !fixtureKeyword.isEmpty)
        _hotWords = State(initialValue: fixtureHotWords)
        _hotLoaded = State(initialValue: true)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SodaPageHeader(eyebrow: "Soda · Search", title: "搜索",
                               subtitle: searched ? "结果按单曲、歌手、专辑和歌单整理。" : "输入歌名或歌手，马上开听。")
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.top, SodaSpacing.sm).padding(.bottom, SodaSpacing.md)
                SodaSearchField(text: $keyword) {
                    recordHistory()
                    runSearch()
                }
                .padding(.horizontal, SodaLayout.inset)
                .padding(.bottom, SodaSpacing.md)
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: SodaSpacing.sm) {
                            ForEach(suggestions, id: \.self) { word in
                                Button { pickWord(word) } label: {
                                    Label(word,
                                          systemImage: "magnifyingglass")
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .padding(.horizontal, 14)
                                        .frame(minHeight: SodaLayout.touchTarget)
                                        .background(Color.primary.opacity(0.045),
                                                    in: Capsule())
                                        .overlay(Capsule().strokeBorder(
                                            Color.primary.opacity(0.06),
                                            lineWidth: SodaElevation.hairline))
                                }
                                .buttonStyle(SodaPressButtonStyle())
                            }
                        }
                        .padding(.horizontal, SodaLayout.inset)
                    }
                    .padding(.bottom, SodaSpacing.sm)
                }
                if searched {
                    SodaSegmentedControl(
                        titles: ["单曲", "歌手", "专辑", "歌单"],
                        selection: $tab)
                        .padding(.horizontal, SodaLayout.inset)
                        .padding(.bottom, SodaSpacing.sm)
                }
                if !failedPlatforms.isEmpty {
                    Button("\(failedPlatforms.joined(separator: "、")) \(failureSummary ?? "搜索失败")，结果不完整，点重试") {
                        runSearch()
                    }
                    .font(.caption).foregroundStyle(.orange)
                    .frame(minHeight: SodaLayout.touchTarget)
                    .accessibilityHint("重新搜索")
                    .padding(.bottom, 6)
                }
                content
            }
            .themeBackground()
            .navigationDestination(isPresented: Binding(
                get: { route != nil },
                set: { if !$0 { route = nil } })) {
                switch route {
                case .artist(let artist): ArtistView(artist: artist)
                case .album(let album): AlbumView(album: album)
                case .playlist(let hit): PlaylistHitView(hit: hit)
                case nil: EmptyView()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: keyword) { _ in
                // Clearing the field is an explicit reset, not a
                // query worth debouncing. Invalidate old requests now
                // so stale results disappear immediately.
                debounceTask?.cancel()
                if keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    runSearch()
                    return
                }
                // One cancellable debounce: fast typing cancels
                // the pending search instead of stacking sleeps
                // that only the generation check would discard.
                generation += 1
                let gen = generation
                debounceTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled, gen == generation else { return }
                    runSearch()
                }
            }
            .onDisappear {
                // Invalidate every in-flight response before cancelling.
                // Some URLSession-backed services may still return after
                // cancellation; the generation guard prevents a stale
                // page from writing into state when this view is reopened.
                generation += 1
                debounceTask?.cancel()
                debounceTask = nil
                searchTasks.forEach { $0.cancel() }
                searchTasks = []
                loadMoreTask?.cancel()
                loadMoreTask = nil
                hotWordsTask?.cancel()
                hotWordsTask = nil
                loadingMore = false
            }
        }
    }
    /// Input suggestions from history + hot words: prefix
    /// matches first, then contains matches, never the exact
    /// text already typed. Hidden once results for this exact
    /// keyword are on screen.
    private var suggestions: [String] {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, searchedKeyword != key || searching
        else { return [] }
        let lowered = key.lowercased()
        var seen = Set<String>()
        var prefix: [String] = []
        var contains: [String] = []
        for word in history + hotWords {
            let candidate = word.trimmingCharacters(in: .whitespaces)
            guard !candidate.isEmpty, candidate != key,
                  seen.insert(candidate.lowercased()).inserted
            else { continue }
            if candidate.lowercased().hasPrefix(lowered) {
                prefix.append(candidate)
            } else if candidate.lowercased().contains(lowered) {
                contains.append(candidate)
            }
        }
        return Array((prefix + contains).prefix(8))
    }
    @ViewBuilder private var content: some View {
        if searching && results.isEmpty && artists.isEmpty {
            SodaLoadingState(text: "搜索中").frame(maxHeight: .infinity)
        } else if !searched {
            List {
                if !history.isEmpty {
                    Section {
                        FlowChips(words: history, onPick: pickWord) { word in
                            history.removeAll { $0 == word }
                            UserDefaults.standard.set(history, forKey: "soda.searchHistory")
                        }
                        .listRowSeparator(.hidden)
                    } header: {
                        SodaSectionHeader(title: "搜索历史", subtitle: "点词条直接搜索",
                                          actionTitle: "清空") {
                            history = []
                            UserDefaults.standard.removeObject(forKey: "soda.searchHistory")
                        }.textCase(nil)
                    }
                    .listRowBackground(Color.clear)
                }
                if !hotWords.isEmpty {
                    Section {
                        ForEach(Array(hotWords.prefix(20).enumerated()), id: \.offset) { index, word in
                            Button {
                                pickWord(word)
                            } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(.body.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(index < 3 ? sodaColor : .secondary)
                                        .frame(width: 24, alignment: .trailing)
                                    Text(word).foregroundStyle(.primary).lineLimit(1)
                                    Spacer()
                                    if index < 3 {
                                        Image(systemName: "flame.fill")
                                            .font(.caption).foregroundStyle(sodaColor)
                                    }
                                }
                                .frame(minHeight: SodaLayout.touchTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    } header: {
                        SodaSectionHeader(title: "热门搜索", subtitle: "大家最近在听什么").textCase(nil)
                    }
                    .listRowBackground(Color.clear)
                } else if !hotLoaded {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("加载热门搜索").foregroundStyle(.secondary)
                        }
                    } header: {
                        SodaSectionHeader(title: "热门搜索", subtitle: "正在整理").textCase(nil)
                    }
                    .listRowBackground(Color.clear)
                } else if history.isEmpty {
                    Section {
                        SodaEmptyState(title: "搜一首歌开始听",
                                       icon: "magnifyingglass",
                                       message: "输入歌名或歌手，搜索历史和热门搜索会出现在这里。")
                            .listRowSeparator(.hidden)
                    }
                    .listRowBackground(Color.clear)
                }
                Color.clear.frame(height: 90).listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listRowSeparatorTint(Color.primary.opacity(0.07))
            .onAppear { loadHotWords() }
            .refreshable { await refreshHotWords() }
        } else {
            List {
              Section {
                switch tab {
                case 1:
                    if artists.isEmpty && !searching { metaEmptyState(title: "没搜到歌手", icon: "person.crop.circle.badge.questionmark", message: "换个名字或去掉版本后缀再试。") }
                    ForEach(artists) { artist in
                        Button { route = .artist(artist) } label: {
                            SodaResultCard(title: artist.name, subtitle: artist.detail, cover: artist.cover, circular: true, badge: "歌手")
                        }.buttonStyle(SodaPressButtonStyle()).listRowSeparator(.hidden)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                case 2:
                    if albums.isEmpty && !searching { metaEmptyState(title: "没搜到专辑", icon: "square.stack", message: "换个专辑名再试。") }
                    ForEach(albums) { album in
                        Button { route = .album(album) } label: {
                            SodaResultCard(title: album.name, subtitle: album.artist + " · " + album.detail, cover: album.cover, badge: "专辑")
                        }.buttonStyle(SodaPressButtonStyle()).listRowSeparator(.hidden)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                case 3:
                    if playlists.isEmpty && !searching { metaEmptyState(title: "没搜到歌单", icon: "music.note.list", message: "换个关键词再试。") }
                    ForEach(playlists) { hit in
                        Button { route = .playlist(hit) } label: {
                            SodaResultCard(title: hit.name, subtitle: hit.detail, cover: hit.cover, badge: "歌单")
                        }.buttonStyle(SodaPressButtonStyle()).listRowSeparator(.hidden)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                default:
                    if results.isEmpty && !searching { SodaEmptyState(title: "没搜到歌曲", icon: "magnifyingglass", message: "检查关键词，或去掉 Live、伴奏等后缀。") }
                    if searching && !results.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在更新结果").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !results.isEmpty {
                        Text("已显示 \(results.count) 首\(hasMore ? "，下滑继续加载" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(results.enumerated()),
                            id: \.element.id) { index, song in
                        SongRow(song: song, list: results)
                            .onAppear {
                                // Infinite scroll: start the next page when
                                // one of the last rows appears, no manual
                                // button hunt under the mini player.
                                if hasMore, !loadingMore, !loadMoreStalled,
                                   index >= results.count - 8 {
                                    loadMore()
                                }
                            }
                    }
                    if hasMore {
                        SodaButton(title: loadingMore ? "加载中…" : "加载更多",
                                   icon: "chevron.down", kind: .ghost,
                                   isLoading: loadingMore) {
                            loadMoreStalled = false
                            loadMore()
                        }
                        .disabled(loadingMore)
                        .onAppear { if !loadingMore, !loadMoreStalled { loadMore() } }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                }
              }
              .listRowBackground(Color.clear)
            }.listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listRowSeparatorTint(Color.primary.opacity(0.07))
        }
    }
    @ViewBuilder
    private func metaEmptyState(title: String, icon: String,
                                message: String) -> some View {
        if metaFailed {
            SodaErrorState(message: "这一栏加载失败，检查网络后重试。") {
                runSearch()
            }
        } else {
            SodaEmptyState(title: title, icon: icon, message: message)
        }
    }
    func loadHotWords(force: Bool = false) {
        guard !isFixture, force || !hotLoaded else { return }
        hotWordsTask?.cancel()
        hotWordsTask = Task {
            await refreshHotWords()
            if !Task.isCancelled { hotWordsTask = nil }
        }
    }
    func refreshHotWords() async {
        let words = await SearchService.hotKeywords()
        guard !Task.isCancelled else { return }
        if !words.isEmpty { hotWords = words }
        hotLoaded = true
    }
    func recordHistory(_ word: String? = nil) {
        let key = (word ?? keyword).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        history.removeAll { $0 == key }
        history.insert(key, at: 0)
        history = Array(history.prefix(20))
        UserDefaults.standard.set(history, forKey: "soda.searchHistory")
    }
    func pickWord(_ word: String) {
        recordHistory(word)
        // Setting the keyword already triggers the debounced
        // search; calling runSearch too fired every request twice.
        if keyword == word { runSearch() } else { keyword = word }
    }
    func runSearch() {
        // A new search cancels the old one's requests outright;
        // the generation check stays as the second line so a
        // late answer can never overwrite newer results.
        searchTasks.forEach { $0.cancel() }
        searchTasks = []
        loadMoreTask?.cancel()
        if !searched { tab = 0 }
        loadingMore = false
        // Invalidate old responses even when the new query is empty.
        // The partial-results callback can otherwise repopulate a
        // cleared search field with data from the previous request.
        generation += 1
        let gen = generation
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        searchedKeyword = key
        guard !key.isEmpty else {
            results = []; artists = []; albums = []; playlists = []
            searched = false; searching = false
            failedPlatforms = []; failureSummary = nil; metaFailed = false
            hasMore = false; platformPages = [:]
            return
        }
        searched = true
        SodaEventStore.shared.record(.searchPerformed, detail: key, source: "search")
        platformPages = [:]; hasMore = false; failedPlatforms = []
        failureSummary = nil; metaFailed = false; loadMoreStalled = false
        // Cached results show at once, marked as updating until
        // the fresh answer lands.
        if let hit = SearchService.cached(key) { results = hit; hasMore = true }
        searching = true
        let metaTask = Task {
            do {
                async let foundArtists = SearchService.searchArtistsOrThrow(key)
                async let foundAlbums = SearchService.searchAlbumsOrThrow(key)
                async let foundPlaylists = SearchService.searchPlaylistsOrThrow(key)
                let (a, al, pl) = try await (foundArtists, foundAlbums, foundPlaylists)
                guard !Task.isCancelled, gen == generation else { return }
                artists = a; albums = al; playlists = pl
            } catch {
                guard !Task.isCancelled, gen == generation,
                      !(error is CancellationError) else { return }
                // A failed request is not "no matches": the tabs
                // show a retry state instead of an empty one.
                metaFailed = true
            }
        }
        let songsTask = Task {
            let found = await SearchService.searchPage(key, page: 0) { partial in
                Task { @MainActor in
                    if gen == generation { results = partial }
                }
            }
            guard !Task.isCancelled, gen == generation else { return }
            results = found.songs; searching = false
            failedPlatforms = found.failedPlatforms
            failureSummary = found.failureSummary; hasMore = found.hasMore
            platformPages = found.nextPages
        }
        searchTasks = [metaTask, songsTask]
    }
    func loadMore() {
        let key = searchedKeyword
        guard !key.isEmpty, hasMore, !loadingMore else { return }
        loadingMore = true
        let gen = generation
        let pages = platformPages.isEmpty
            ? ["线路一": 1, "线路二": 1, "线路三": 1] : platformPages
        loadMoreTask = Task {
            let found = await SearchService.searchPage(key, pages: pages)
            // A cancelled load-more (leaving the page) used to
            // leave loadingMore set forever, disabling the button
            // and the infinite scroll on return.
            if gen == generation, Task.isCancelled {
                loadingMore = false
            } else if !Task.isCancelled, gen == generation {
                var seen = Set(results.map(\.id))
                let added = found.songs.filter { seen.insert($0.id).inserted }
                results += added
                // A round that added nothing because a platform failed
                // must not auto-retry in a loop; manual tap retries it.
                loadMoreStalled = added.isEmpty && !found.failedPlatforms.isEmpty
                platformPages = found.nextPages
                // Keep paging while any platform still has pages, even if
                // this round added nothing new (failed platform retries
                // its own page; exhausted ones are skipped).
                hasMore = found.hasMore
                failedPlatforms = found.failedPlatforms
                failureSummary = found.failureSummary
                loadingMore = false
            }
        }
    }
}

private struct FlowChips: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let words: [String]
    let onPick: (String) -> Void
    let onDelete: (String) -> Void
    var body: some View {
        // Two-column chips keep long histories compact while each
        // word still has its own delete target.
        LazyVGrid(columns: [GridItem(.flexible(), spacing: SodaSpacing.sm),
                            GridItem(.flexible(), spacing: SodaSpacing.sm)], spacing: SodaSpacing.sm) {
            ForEach(words, id: \.self) { word in
                HStack(spacing: 4) {
                    Button { onPick(word) } label: {
                        Label(word, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.medium)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    SodaIconButton(icon: "xmark.circle.fill",
                                   label: "删除搜索历史 \(word)") {
                        onDelete(word)
                    }
                }
                .padding(.leading, SodaSpacing.md)
                .background(Color.primary.opacity(0.045), in: Capsule())
                .overlay(Capsule().strokeBorder(
                    Color.primary.opacity(0.06),
                    lineWidth: SodaElevation.hairline))
            }
        }
    }
}

/// Document picker that copies picked files into the app sandbox.
final class LocalAudioPicker: NSObject, UIDocumentPickerDelegate {
    private static var retained: LocalAudioPicker?
    private let onPick: ([URL]) -> Void
    private init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
    static func present(types: [UTType], multiple: Bool = true,
                        onPick: @escaping ([URL]) -> Void) {
        let picker = LocalAudioPicker(onPick: onPick)
        retained = picker
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.allowsMultipleSelection = multiple
        controller.delegate = picker
        guard let top = topViewController() else { retained = nil; return }
        top.present(controller, animated: true)
    }
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        onPick(urls)
        Self.retained = nil
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Self.retained = nil
    }
}

