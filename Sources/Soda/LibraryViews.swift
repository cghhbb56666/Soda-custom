import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct LibraryView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    // .audio alone greys out flac/aac files in the picker; list extensions too.
    static let audioTypes: [UTType] = {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        for ext in ["flac", "aac", "m4a", "alac", "caf", "mp4", "mov", "m4r", "aif"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }()
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showImport = false
    @State private var showCreate = false
    @State private var newName = ""
    @State private var message: String?
    @State private var coverTargetID: String?
    @State private var importDone = 0
    @State private var importTotal = 0
    @State private var showCoverPicker = false
    @State private var coverItem: PhotosPickerItem?
    // One route value for the whole quick-action grid. Four
    // NavigationLinks inside a single List row share the row's
    // activation: one tap pushed several destinations at once
    // (wrong page, or every page stacked). Buttons set exactly
    // one route and a single navigationDestination pushes it.
    private enum LibraryRoute: String, Identifiable {
        case liked, recent, downloads, report
        case favouriteArtists, favouriteAlbums
        var id: String { rawValue }
    }
    @State private var route: LibraryRoute?
    /// Playlist awaiting the delete confirmation; swipe and the
    /// context menu both land here instead of deleting at once.
    @State private var pendingDeletePlaylist: Playlist?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: SodaSpacing.lg) {
                        SodaPageHeader(eyebrow: "Soda · Library", title: "资料库",
                                       subtitle: "喜欢、歌单、下载和本地音乐都在这里。")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                                  spacing: SodaSpacing.md) {
                            Button { route = .liked } label: {
                                SodaQuickAction(title: "我喜欢的音乐", detail: "点亮的歌曲", icon: "heart.fill", count: library.liked.count, emphasized: true)
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                            Button { route = .recent } label: {
                                SodaQuickAction(title: "最近播放", detail: "刚刚听过", icon: "clock.fill", count: library.recent.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                            Button { route = .downloads } label: {
                                SodaQuickAction(title: "已下载 / 本地", detail: "断网也能听", icon: "arrow.down.circle.fill", count: library.downloads.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                            Button { route = .report } label: {
                                SodaQuickAction(title: "听歌报告", detail: "你的听歌足迹", icon: "chart.bar.fill")
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                            Button { route = .favouriteArtists } label: {
                                SodaQuickAction(title: "收藏歌手", detail: "收藏的歌手", icon: "person.crop.circle.fill", count: library.favouriteArtists.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                            Button { route = .favouriteAlbums } label: {
                                SodaQuickAction(title: "收藏专辑", detail: "收藏的专辑", icon: "square.stack.fill", count: library.favouriteAlbums.count)
                                    .contentShape(Rectangle())
                            }.buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: SodaSpacing.sm, leading: SodaLayout.inset,
                                              bottom: SodaSpacing.md, trailing: SodaLayout.inset))
                }
                .listRowBackground(Color.clear)
                Section {
                    if library.playlists.isEmpty {
                        SodaEmptyState(title: "还没有歌单", icon: "music.note.list",
                                       message: "新建一个，或导入现成歌单。")
                            .listRowSeparator(.hidden)
                    }
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            SongListView(
                                title: playlist.name, songs: playlist.songs,
                                live: .playlist(playlist.id),
                                cover: playlist.coverFile.map {
                                    Library.coverURL($0).path
                                } ?? playlist.songs.first?.cover,
                                subtitle: playlist.creator,
                                intro: playlist.description,
                                sharePayload: .ownPlaylist(playlist))
                        } label: {
                            HStack(spacing: 12) {
                                if let coverFile = playlist.coverFile {
                                    // Cached loader, not a synchronous
                                    // file decode in the row body on
                                    // every render while scrolling.
                                    SodaArtwork(cover: Library.coverURL(coverFile).path,
                                                size: SodaLayout.trackArtwork)
                                } else if let first = playlist.songs.first {
                                    SodaArtwork(cover: first.cover,
                                                size: SodaLayout.trackArtwork)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: SodaLayout.artworkRadius(forSize: SodaLayout.trackArtwork), style: .continuous).fill(Color.primary.opacity(0.06))
                                        Image(systemName: "music.note.list").foregroundStyle(.secondary)
                                    }.frame(width: SodaLayout.trackArtwork, height: SodaLayout.trackArtwork)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(playlist.name)
                                        .font(.body.weight(.medium))
                                        .tracking(-0.2).lineLimit(1)
                                    Text("\(playlist.songs.count) 首")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }.padding(.vertical, 2)
                        }
                        .contextMenu {
                            Button {
                                coverTargetID = playlist.id
                                showCoverPicker = true
                            } label: { Label("更换封面", systemImage: "photo") }
                            Button(role: .destructive) {
                                pendingDeletePlaylist = playlist
                            } label: { Label("删除歌单", systemImage: "trash") }
                            if playlist.coverFile != nil {
                                Button(role: .destructive) {
                                    library.clearPlaylistCover(playlist.id)
                                } label: { Label("恢复默认封面", systemImage: "arrow.uturn.backward") }
                            }
                        }
                    }
                    .onDelete { offsets in
                        // Deleting a playlist is not undoable, so
                        // the swipe asks first like every other
                        // delete in the app.
                        if let first = offsets.first {
                            pendingDeletePlaylist = library.playlists[first]
                        }
                    }
                } header: {
                    SodaSectionHeader(title: "我的歌单", subtitle: library.playlists.isEmpty ? "从这里开始整理" : "共 \(library.playlists.count) 个，长按换封面，左滑删除")
                        .textCase(nil)
                }
                .listRowBackground(Color.clear)
                Section {
                    VStack(spacing: SodaSpacing.sm) {
                        SodaButton(title: "新建歌单", icon: "plus", kind: .primary) {
                            showCreate = true
                        }
                        HStack(spacing: SodaSpacing.sm) {
                            SodaButton(title: "导入歌单", icon: "link",
                                       kind: .secondary) {
                                showImport = true
                            }
                            SodaButton(title: importTotal > 0
                                           ? "导入中 \(importDone)/\(importTotal)"
                                           : "本地音频",
                                       icon: "folder", kind: .secondary,
                                       isLoading: importTotal > 0) {
                                presentLocalAudioPicker()
                            }
                            .disabled(importTotal > 0)
                        }
                        Text("删除歌单只移除列表，不会删除已下载的本地文件。")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: SodaSpacing.md, leading: SodaLayout.inset,
                                              bottom: 110, trailing: SodaLayout.inset))
                } header: {
                    SodaSectionHeader(title: "添加音乐", subtitle: "新建、导入或添加本地文件").textCase(nil)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .themeBackground()
            .overlay(alignment: .top) {
                if importTotal > 0 {
                    HStack(spacing: 8) {
                        SodaProgressBar(fraction: Double(importDone)
                                            / Double(max(importTotal, 1)))
                            .frame(width: 90)
                        Text("正在导入本地音频 \(importDone)/\(importTotal)")
                            .font(.caption.weight(.medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 6)
                }
            }
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "删除歌单「\(pendingDeletePlaylist?.name ?? "")」？",
                isPresented: Binding(
                    get: { pendingDeletePlaylist != nil },
                    set: { if !$0 { pendingDeletePlaylist = nil } }),
                titleVisibility: .visible) {
                Button("删除歌单", role: .destructive) {
                    if let pendingDeletePlaylist {
                        library.deletePlaylist(pendingDeletePlaylist.id)
                    }
                    pendingDeletePlaylist = nil
                }
                Button("取消", role: .cancel) { pendingDeletePlaylist = nil }
            } message: {
                Text("歌单里的歌曲记录会一起移除，已下载的本地文件不受影响。")
            }
            // navigationDestination(item:) is iOS 17; deployment is
            // iOS 16, so drive the same single push with isPresented.
            .navigationDestination(isPresented: Binding(
                get: { route != nil },
                set: { if !$0 { route = nil } }
            )) {
                switch route ?? .liked {
                case .liked:
                    SongListView(title: "我喜欢的音乐", songs: library.liked, live: .liked)
                case .recent:
                    SongListView(title: "最近播放", songs: library.recent, live: .recent)
                case .downloads:
                    DownloadsView()
                case .report:
                    ReportView()
                case .favouriteArtists:
                    FavouriteArtistsView()
                case .favouriteAlbums:
                    FavouriteAlbumsView()
                }
            }
            .sheet(isPresented: $showImport) { ImportView().sodaBottomSheet(.medium) }
            .photosPicker(isPresented: $showCoverPicker, selection: $coverItem, matching: .images)
            .onChange(of: coverItem) { item in
                guard let item, let target = coverTargetID else { return }
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data),
                       let jpeg = image.jpegData(compressionQuality: 0.85) {
                        library.setPlaylistCover(target, jpeg: jpeg)
                    } else {
                        message = "封面读取失败，换一张试试"
                    }
                    coverItem = nil; coverTargetID = nil
                }
            }
            .alert("新建歌单", isPresented: $showCreate) {
                TextField("歌单名", text: $newName)
                Button("取消", role: .cancel) { newName = "" }
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.addPlaylist(name: name, songs: []) }
                    newName = ""
                }
            }
            .background {
                Color.clear
                    .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                        Button("好") { message = nil }
                    } message: { Text(message ?? "") }
            }
        }
    }
    // UIKit document picker with asCopy: the system hands over a
    // copy inside the app sandbox (iCloud files are downloaded by
    // the system first), so no security-scope dance can silently
    // fail after tapping Open. The SwiftUI fileImporter stacked
    // with the sheet/alerts on this page swallowed the callback.
    private func presentLocalAudioPicker() {
        guard importTotal == 0 else { return }
        LocalAudioPicker.present(types: Self.audioTypes) { urls in
            Task { @MainActor in
                // Let the picker finish dismissing before any alert.
                try? await Task.sleep(nanoseconds: 400_000_000)
                importDone = 0; importTotal = urls.count
                var ok = 0; var failed: [String] = []
                for url in urls {
                    if await importLocal(url) { ok += 1 }
                    else { failed.append(url.lastPathComponent) }
                    importDone += 1
                }
                importTotal = 0; importDone = 0
                message = failed.isEmpty
                    ? "已导入 \(ok) 个文件，在「已下载 / 本地」里"
                    : "导入成功 \(ok) 个，失败 \(failed.count) 个：\(failed.joined(separator: "、"))"
            }
        }
    }
    private func libraryRow(_ title: String, icon: String, color: Color, count: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(LinearGradient(colors: [color.opacity(0.85), color],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: color.opacity(0.30), radius: 5, y: 2)
            Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
            Spacer()
            if let count {
                Text("\(count)").font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }.padding(.vertical, 3)
        .contentShape(Rectangle())
    }
    @MainActor
    func importLocal(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty { ext = "m4a" }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        if dest.pathExtension.isEmpty { dest = dest.appendingPathExtension(ext) }
        if FileManager.default.fileExists(atPath: dest.path) {
            // Second-resolution stamps collide inside one batch;
            // a short unique suffix never overwrites a sibling.
            let stem = url.deletingPathExtension().lastPathComponent
            dest = dir.appendingPathComponent(
                "\(stem)-\(UUID().uuidString.prefix(8)).\(ext)")
        }
        // The picker already copied the file into our sandbox;
        // move it into Downloads (copy as fallback).
        let copied: Bool = await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { return true }
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                return (try? data.write(to: dest, options: .atomic)) != nil
            }
            return false
        }.value
        guard copied else { return false }
        // A file the player cannot decode must not import as a
        // song that only fails on tap: check playability now,
        // transcode what the system can read but not stream,
        // and report the rest as a failed import.
        var playableDest = dest
        let probe = AVURLAsset(url: dest)
        let isPlayable = (try? await probe.load(.isPlayable)) ?? false
        let hasAudio = ((try? await probe.loadTracks(
            withMediaType: .audio)) ?? []).isEmpty == false
        if !isPlayable || !hasAudio {
            // Unique output name: deleting a same-name .m4a first
            // destroyed an existing download when conversion then
            // failed.
            let converted = dir.appendingPathComponent(
                dest.deletingPathExtension().lastPathComponent
                    + "-" + String(UUID().uuidString.prefix(8)) + ".m4a")
            let session = AVAssetExportSession(
                asset: probe, presetName: AVAssetExportPresetAppleM4A)
            var convertedOK = false
            if let session {
                session.outputURL = converted
                session.outputFileType = .m4a
                convertedOK = await withCheckedContinuation { cont in
                    session.exportAsynchronously {
                        cont.resume(returning: session.status == .completed)
                    }
                }
            }
            if convertedOK,
               FileManager.default.fileExists(atPath: converted.path) {
                try? FileManager.default.removeItem(at: dest)
                playableDest = converted
            } else {
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.removeItem(at: converted)
                return false
            }
        }
        var name = url.deletingPathExtension().lastPathComponent
        var artist = "本地"
        var album = ""
        var cover: String? = nil
        var durationMS = 0
        let asset = AVURLAsset(url: playableDest)
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                if item.commonKey == .commonKeyTitle,
                   let v = try? await item.load(.stringValue), !v.isEmpty { name = v }
                if item.commonKey == .commonKeyArtist,
                   let v = try? await item.load(.stringValue), !v.isEmpty { artist = v }
                if item.commonKey == .commonKeyAlbumName,
                   let v = try? await item.load(.stringValue), !v.isEmpty { album = v }
                if item.commonKey == .commonKeyArtwork,
                   let data = try? await item.load(.dataValue), !data.isEmpty {
                    // Embedded cover saved beside the downloads so
                    // rows and the player can show it offline.
                    let dir = FileManager.default.urls(
                        for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("local-covers", isDirectory: true)
                    try? FileManager.default.createDirectory(
                        at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent(
                        playableDest.deletingPathExtension().lastPathComponent + ".jpg")
                    if (try? data.write(to: file, options: .atomic)) != nil {
                        cover = file.path
                    }
                }
            }
        }
        if let d = try? await asset.load(.duration), d.isNumeric {
            durationMS = Int(CMTimeGetSeconds(d) * 1000)
        }
        // "歌手 - 歌名" file names with no embedded tags: split
        // so the online match has a real title and artist.
        if artist == "本地" {
            for separator in [" - ", " – ", " — "] {
                let parts = name.components(separatedBy: separator)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if parts.count == 2 {
                    artist = parts[0]; name = parts[1]
                    break
                }
            }
        }
        var song = Song(name: name, artist: artist, album: album, cover: cover,
                        durationMS: durationMS,
                        platform: .local, handle: playableDest.lastPathComponent,
                        localFile: playableDest.lastPathComponent)
        // Whatever the file itself does not carry (cover, album,
        // artist) is filled from an online same-song match.
        song = await SearchService.enrichLocal(song)
        library.addDownload(song)
        return true
    }
}

/// In-list search + sort for detail pages, pure so the rules
/// are testable: query matches title / artist / album, sorting
/// never mutates the stored order (editing uses stored order).
enum SongListFilter {
    enum Sort: String, CaseIterable, Identifiable {
        case original, title, artist, duration
        var id: String { rawValue }
        var title: String {
            switch self {
            case .original: return "默认顺序"
            case .title: return "按歌名"
            case .artist: return "按歌手"
            case .duration: return "按时长"
            }
        }
    }

    struct Row {
        var index: Int
        var song: Song
    }

    /// Filtered + sorted rows carrying their original index, so
    /// an album keeps its real track numbers while searching.
    static func apply(_ songs: [Song], query: String,
                      sort: Sort) -> [Row] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        var rows = Array(songs.enumerated()).map {
            Row(index: $0.offset, song: $0.element)
        }
        if !needle.isEmpty {
            rows = rows.filter {
                $0.song.name.lowercased().contains(needle)
                    || $0.song.artist.lowercased().contains(needle)
                    || $0.song.album.lowercased().contains(needle)
            }
        }
        switch sort {
        case .original:
            break
        case .title:
            rows.sort { $0.song.name.localizedStandardCompare($1.song.name) == .orderedAscending }
        case .artist:
            rows.sort {
                let byArtist = $0.song.artist.localizedStandardCompare($1.song.artist)
                if byArtist != .orderedSame { return byArtist == .orderedAscending }
                return $0.song.name.localizedStandardCompare($1.song.name) == .orderedAscending
            }
        case .duration:
            rows.sort { $0.song.durationMS < $1.song.durationMS }
        }
        return rows
    }
}

struct SongListView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @State private var downloading = false
    @State private var downloadDone = 0
    @State private var downloadTotal = 0
    @State private var message: String?
    @State private var query = ""
    @State private var sort: SongListFilter.Sort = .original
    @State private var editing = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var showArtistInfo = false
    @State private var showSearch = false
    @State private var showAllSongs = false
    let title: String; let songs: [Song]
    // Library-backed lists must read current library data, not
    // the snapshot captured when the row was tapped: unliking or
    // adding a song inside the page otherwise never shows until
    // the page is reopened. Search/album/artist pages keep the
    // static list they were handed.
    enum LiveSource {
        case liked, recent, playlist(String)
    }
    var live: LiveSource? = nil
    private var liveSongs: [Song] {
        switch live {
        case .liked: return library.liked
        case .recent: return library.recent
        case .playlist(let id):
            return library.playlists.first { $0.id == id }?.songs ?? []
        case nil: return songs
        }
    }
    private var displayTitle: String {
        if case .playlist(let id) = live,
           let name = library.playlists.first(where: { $0.id == id })?.name {
            return name
        }
        return title
    }
    var cover: String? = nil
    var subtitle: String? = nil
    var circular = false
    var albumStyle = false
    var loadingMore = false
    /// Favourite toggle shown under the hero actions (artist /
    /// album / remote playlist). Nil hides it; local playlists
    /// are already owned, so they edit instead of favouriting.
    struct FavouriteAction {
        var isOn: Bool
        var label: String
        var toggle: () -> Void
    }
    var favourite: FavouriteAction? = nil
    /// Ranked hot songs above the full list (artist page).
    var featuredTitle: String? = nil
    var featuredSongs: [Song] = []
    /// Artist page: the full list starts after the featured
    /// songs instead of repeating them. Searching / sorting
    /// still covers every song.
    var skipFeaturedInList = false
    /// Introduction under the hero (artist bio, playlist
    /// description). Nil or empty shows nothing.
    var intro: String? = nil
    /// Share payload (cover image + deep link) offered by
    /// the toolbar share action. Nil hides it.
    var sharePayload: SodaSharePayload? = nil
    /// Full metadata line replacing the default count line
    /// (album page: date · kind · tracks · total length).
    var metadataLine: String? = nil
    /// Tappable hero subtitle (album page artist name).
    var onSubtitleTap: (() -> Void)? = nil
    /// Extra sections between the featured songs and the
    /// full list (artist page albums / EP & singles). Hidden
    /// while searching so the results stay the whole page.
    var leading: AnyView? = nil
    /// Extra sections under the songs (related albums,
    /// similar artists). Hidden while searching.
    var trailing: AnyView? = nil
    /// Artist page: the featured section carries a
    /// "全部歌曲" entry that opens the whole catalogue on
    /// its own page, and the separate remainder list under
    /// the shelves goes away. Searching / sorting still
    /// covers every song. Off everywhere else.
    var featuredExpandsToAll = false
    /// Artist page layout: portrait hero with the name and
    /// info / play / favourite circles, the latest-album
    /// card under it, then the song ranking, then the
    /// album / EP shelves in `trailing`.
    var artistStyle = false
    /// Card between the hero and the featured section
    /// (artist page latest album). Hidden while searching.
    var preFeatured: AnyView? = nil
    /// Motion-art loop for the hero (artist pages).
    var heroMotionURL: String? = nil
    /// Genre / biography for the artist info sheet the
    /// hero i button opens. Nil hides that row.
    var infoGenre: String? = nil
    var infoBio: String? = nil

    private var isOwnPlaylist: Bool {
        if case .playlist = live { return true }
        return false
    }
    /// Editing is only for lists the user owns. Remote detail
    /// pages (artist / album / shared playlist) have no edit
    /// affordance at all, and a filtered or sorted view cannot
    /// edit because its rows no longer map to stored positions.
    private var canEdit: Bool {
        live != nil && query.isEmpty && sort == .original
    }
    private var rows: [SongListFilter.Row] {
        // Featured songs already show above; repeating them at
        // the top of the full list reads as duplicates. Only
        // while unfiltered, and never for owned lists whose row
        // offsets map back to stored positions.
        if skipFeaturedInList, live == nil, !isFiltering,
           !featuredSongs.isEmpty {
            return SongListFilter.apply(
                Array(liveSongs.dropFirst(featuredSongs.count)),
                query: query, sort: sort)
        }
        return SongListFilter.apply(liveSongs, query: query, sort: sort)
    }
    private var isFiltering: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || sort != .original
    }
    private var totalDurationText: String {
        let minutes = liveSongs.reduce(0) { $0 + $1.durationMS } / 60000
        guard minutes > 0 else { return "" }
        return minutes >= 60 ? " · \(minutes / 60) 小时 \(minutes % 60) 分钟"
            : " · \(minutes) 分钟"
    }

    var body: some View {
        Group {
            if liveSongs.isEmpty {
                SodaEmptyState(title: "还没有歌曲", icon: "music.note", message: "收藏或添加歌曲后会出现在这里。").frame(maxHeight: .infinity)
            } else {
                let currentRows = rows
                let currentSongs = currentRows.map(\.song)
                List {
                    Section {
                        DetailHero(cover: cover ?? liveSongs.first?.cover, title: displayTitle,
                                   subtitle: artistStyle ? nil : subtitle,
                                   metadata: artistStyle ? nil
                                       : metadataLine
                                       ?? "\(liveSongs.count) 首歌曲\(totalDurationText)",
                                   circular: circular,
                                   artistStyle: artistStyle,
                                   motionURL: heroMotionURL,
                                   onSubtitleTap: onSubtitleTap) {
                            if artistStyle {
                                artistHeroActions
                            } else {
                            // Play / shuffle / favourite share one
                            // row: a third stacked capsule pushed
                            // the first song below the fold.
                            HStack(spacing: SodaSpacing.md) {
                                PlayShuffleActions(songs: liveSongs)
                                if let favourite {
                                    Button(action: favourite.toggle) {
                                        Image(systemName: favourite.isOn
                                              ? "heart.fill" : "heart")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(favourite.isOn
                                                ? sodaAccentText : .primary)
                                            .frame(width: 52, height: 52)
                                            .background(.ultraThinMaterial,
                                                        in: Circle())
                                            .overlay(Circle().strokeBorder(
                                                Color.primary.opacity(0.10),
                                                lineWidth: SodaElevation.hairline))
                                            .shadow(color: .black.opacity(0.10),
                                                    radius: 10, y: 4)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(SodaPressButtonStyle())
                                    .accessibilityLabel(favourite.label)
                                    .accessibilityAddTraits(favourite.isOn ? [.isSelected] : [])
                                }
                            }
                            }
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    }
                    .listRowBackground(Color.clear)
                    if let intro, !intro.isEmpty, !isFiltering,
                        !artistStyle {
                        Section {
                            VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                                SodaSectionHeader(title: "简介")
                                Text(intro)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: SodaSpacing.sm,
                                                      leading: SodaLayout.inset,
                                                      bottom: SodaSpacing.md,
                                                      trailing: SodaLayout.inset))
                        }
                        .listRowBackground(Color.clear)
                    }
                    // Search/sort earns its row only on long
                    // lists; on an album tracklist it is clutter
                    // between the hero and the first track.
                    if (liveSongs.count >= 12 && !artistStyle)
                        || showSearch || !query.isEmpty {
                        Section {
                            searchSortBar
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 0, leading: SodaLayout.inset,
                                                          bottom: SodaSpacing.sm,
                                                          trailing: SodaLayout.inset))
                        }
                        .listRowBackground(Color.clear)
                    }
                    if downloading {
                        Section {
                            let current = max(0, liveSongs.compactMap { player.downloadProgress[$0.id] }.first ?? 0)
                            let overall = downloadTotal > 0
                                ? (Double(downloadDone) + current) / Double(downloadTotal) : 0
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("批量下载 \(downloadDone)/\(downloadTotal) 首")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(overall * 100))%")
                                        .font(.subheadline).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                SodaProgressBar(fraction: overall)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    if !isFiltering, let preFeatured {
                        Section {
                            preFeatured
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: SodaSpacing.lg, leading: 0,
                                                          bottom: 0, trailing: 0))
                        }
                        .listRowBackground(Color.clear)
                    }
                    if !isFiltering, featuredTitle != nil, !featuredSongs.isEmpty {
                        Section {
                            featuredHeader
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: SodaSpacing.lg, leading: SodaLayout.inset,
                                                          bottom: SodaSpacing.sm, trailing: SodaLayout.inset))
                            ForEach(Array(featuredSongs.enumerated()),
                                    id: \.offset) { i, song in
                                // Hot rows play in the full
                                // catalogue, so next-track never
                                // stops at the hot-singles
                                // boundary.
                                SongRow(song: song,
                                        list: featuredExpandsToAll
                                            ? liveSongs : featuredSongs,
                                        index: artistStyle ? nil : i + 1,
                                        subtitleOverride: artistStyle
                                            ? (song.album.isEmpty
                                               ? song.artist : song.album)
                                            : nil,
                                        ellipsisMenu: artistStyle)
                            }
                            if featuredExpandsToAll,
                               DetailCatalog.hasSongsBeyondHotSingles(
                                   total: liveSongs.count,
                                   featured: featuredSongs.count) {
                                featuredToggleRow
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    if !isFiltering, let leading {
                        Section {
                            leading
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: SodaSpacing.lg, leading: 0,
                                                          bottom: SodaSpacing.sm, trailing: 0))
                        }
                        .listRowBackground(Color.clear)
                    }
                    // When the featured shelf already shows
                    // every song, a second full list under it
                    // only repeats the page.
                    if (isFiltering || currentRows.isEmpty == false
                        || featuredSongs.isEmpty)
                        && !(featuredExpandsToAll && !isFiltering) {
                    Section {
                        SodaSectionHeader(title: albumStyle ? "曲目" : "歌曲",
                                          subtitle: isFiltering
                                            ? "找到 \(currentRows.count) 首"
                                            : (skipFeaturedInList
                                                && !featuredSongs.isEmpty
                                                && liveSongs.count > featuredSongs.count
                                                ? "其余 \(currentRows.count) 首，点一首直接播放"
                                                : "共 \(liveSongs.count) 首，点一首直接播放"))
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: SodaSpacing.md, leading: SodaLayout.inset,
                                                      bottom: SodaSpacing.sm, trailing: SodaLayout.inset))
                        if currentRows.isEmpty {
                            SodaEmptyState(title: "没有匹配的歌曲", icon: "magnifyingglass",
                                           message: "换个关键词试试。")
                                .listRowSeparator(.hidden)
                        }
                        // Reorder handles only where a stored
                        // order exists (an owned playlist);
                        // liked / recent edit by removal only.
                        if isOwnPlaylist {
                            ForEach(currentRows, id: \.index) { row in
                                SongRow(song: row.song,
                                        list: currentSongs,
                                        index: albumStyle ? row.index + 1 : nil)
                                    .allowsHitTesting(!editing)
                            }
                            .onDelete { offsets in
                                guard editing, canEdit else { return }
                                deleteRows(at: offsets)
                            }
                            .onMove { source, destination in
                                guard editing, canEdit else { return }
                                moveRows(from: source, to: destination)
                            }
                        } else {
                            ForEach(currentRows, id: \.index) { row in
                                SongRow(song: row.song,
                                        list: currentSongs,
                                        index: albumStyle ? row.index + 1 : nil)
                                    .allowsHitTesting(!editing)
                            }
                            .onDelete { offsets in
                                guard editing, canEdit else { return }
                                deleteRows(at: offsets)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    }
                    if loadingMore {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载全部歌曲…")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    if !isFiltering, let trailing {
                        Section {
                            trailing
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: SodaSpacing.lg, leading: 0,
                                                          bottom: SodaSpacing.sm, trailing: 0))
                        }
                        .listRowBackground(Color.clear)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                // Hero artwork to the very top edge, under
                // the status bar and the floating buttons.
                .ignoresSafeArea(edges: .top)
                .scrollContentBackground(.hidden)
                .listRowSeparatorTint(Color.primary.opacity(0.07))
                .environment(\.editMode, .constant(editing ? .active : .inactive))
            }
        }
        .themeBackground()
        .floatingDetailBar(isDark: sodaPalette.isDark)
        .toolbar {
            if liveSongs.count < 12 || artistStyle {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showSearch.toggle()
                            if !showSearch { query = "" }
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel(showSearch ? "关闭列表搜索" : "在列表里搜索")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let sharePayload {
                        Button { SodaShare.present(sharePayload) } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let favourite {
                        Button(action: favourite.toggle) {
                            Label(favourite.label,
                                  systemImage: favourite.isOn ? "heart.fill" : "heart")
                        }
                    }
                    if canEdit {
                        Button {
                            withAnimation { editing.toggle() }
                        } label: {
                            Label(editing ? "完成编辑" : "编辑歌曲",
                                  systemImage: editing ? "checkmark" : "pencil")
                        }
                    }
                    if isOwnPlaylist {
                        Button {
                            renameText = displayTitle
                            showRename = true
                        } label: { Label("重命名歌单", systemImage: "textformat") }
                    }
                    if albumStyle, live == nil {
                        Button {
                            library.addPlaylist(name: displayTitle, songs: liveSongs)
                            message = "整张专辑已收藏到我的歌单"
                        } label: { Label("收藏整张专辑到歌单", systemImage: "heart") }
                    }
                    if artistStyle {
                        Button {
                            player.shuffle = true
                            if let song = liveSongs.randomElement() {
                                player.play(song, in: liveSongs)
                            }
                        } label: {
                            Label("随机播放", systemImage: "shuffle")
                        }
                    }
                    Button { batchDownload() } label: {
                        Label(downloading ? "下载中 \(downloadDone)/\(downloadTotal) · \(downloadTotal > 0 ? Int(Double(downloadDone) / Double(downloadTotal) * 100) : 0)%" : "批量下载全部",
                              systemImage: "arrow.down.circle")
                    }.disabled(downloading)
                    if isOwnPlaylist {
                        Divider()
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: { Label("删除歌单", systemImage: "trash") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if case .playlist(let id) = live {
                    library.renamePlaylist(id, to: renameText)
                }
            }
        }
        .confirmationDialog("删除歌单「\(displayTitle)」？",
                            isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("删除歌单", role: .destructive) {
                if case .playlist(let id) = live {
                    library.deletePlaylist(id)
                }
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("歌单里的歌曲记录会一起移除，已下载的本地文件不受影响。")
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $showArtistInfo) {
            ArtistInfoSheet(
                name: displayTitle,
                cover: cover ?? liveSongs.first?.cover,
                genre: infoGenre,
                bio: infoBio ?? intro,
                songCount: liveSongs.count)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .onChange(of: query) { _ in if editing { editing = false } }
        .onChange(of: sort) { _ in if editing { editing = false } }
        .navigationDestination(isPresented: $showAllSongs) {
            SongListView(title: "全部歌曲", songs: liveSongs,
                         cover: cover ?? liveSongs.first?.cover,
                         subtitle: displayTitle,
                         circular: circular)
        }
    }

    /// Artist hero actions: info, the big white play
    /// circle, favourite — centred under the name.
    private var artistHeroActions: some View {
        let playingHere = player.isPlaying
            && player.current != nil
            && liveSongs.contains { $0.id == player.current?.id }
        return HStack(spacing: 26) {
            Button {
                showArtistInfo = true
            } label: {
                Image(systemName: "info")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(
                        .white.opacity(0.35),
                        lineWidth: SodaElevation.hairline))
                    .contentShape(Circle())
            }
            .buttonStyle(SodaPressButtonStyle())
            .accessibilityLabel("歌手简介")
            Button {
                if playingHere {
                    player.toggle()
                } else if let first = liveSongs.first {
                    player.shuffle = false
                    player.play(first, in: liveSongs)
                }
            } label: {
                Image(systemName: playingHere ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.82))
                    .offset(x: playingHere ? 0 : 3)
                    .frame(width: 80, height: 80)
                    .background(Color.white, in: Circle())
                    .shadow(color: .black.opacity(0.25),
                            radius: 16, y: 6)
                    .contentShape(Circle())
            }
            .buttonStyle(SodaPressButtonStyle())
            .accessibilityLabel(playingHere ? "暂停" : "播放全部")
            if let favourite {
                Button(action: favourite.toggle) {
                    Image(systemName: favourite.isOn
                          ? "star.fill" : "star")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.35),
                            lineWidth: SodaElevation.hairline))
                        .contentShape(Circle())
                }
                .buttonStyle(SodaPressButtonStyle())
                .accessibilityLabel(favourite.label)
                .accessibilityAddTraits(favourite.isOn ? [.isSelected] : [])
            } else {
                Color.clear.frame(width: 56, height: 56)
            }
        }
    }

    /// Featured section header. Kept as its own builder
    /// property: a modifier chained after an if/else inside
    /// the list builder does not type-check.
    @ViewBuilder
    private var featuredHeader: some View {
        if artistStyle {
            rankingHeader
        } else {
            SodaSectionHeader(
                title: featuredTitle ?? "歌曲排行",
                subtitle: "点一首直接播放",
                // Same entry in the header, so opening every
                // song never means scrolling past the hot
                // singles first.
                actionTitle: featuredExpandsToAll
                    && DetailCatalog.hasSongsBeyondHotSingles(
                        total: liveSongs.count,
                        featured: featuredSongs.count)
                    ? "全部歌曲" : nil,
                action: featuredExpandsToAll
                    ? { showAllSongs = true } : nil)
        }
    }

    /// "歌曲排行 >" header: tapping it opens every song on
    /// its own page, same as the row closing the section.
    private var rankingHeader: some View {
        Button {
            if DetailCatalog.hasSongsBeyondHotSingles(
                total: liveSongs.count,
                featured: featuredSongs.count) {
                showAllSongs = true
            }
        } label: {
            HStack(spacing: 6) {
                Text(featuredTitle ?? "歌曲排行")
                    .font(.title2.weight(.bold))
                    .tracking(-0.5)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(minHeight: SodaLayout.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("歌曲排行，打开全部歌曲")
    }

    /// The "全部歌曲" row closing the hot-singles section:
    /// tapping it opens the whole catalogue on its own page
    /// instead of unfolding hundreds of rows inside the
    /// artist page. Full-width soft capsule so it reads as
    /// part of the section, not a stray link.
    private var featuredToggleRow: some View {
        Button {
            showAllSongs = true
        } label: {
            HStack(spacing: SodaSpacing.sm) {
                Image(systemName: "music.note.list")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(sodaAccentText)
                Text("全部歌曲")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: SodaSpacing.sm)
                Text("共 \(liveSongs.count) 首")
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, SodaSpacing.lg)
            .frame(minHeight: 52)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(
                            cornerRadius: SodaRadius.card,
                            style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SodaRadius.card,
                                      style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06),
                              lineWidth: SodaElevation.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(SodaPressButtonStyle())
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: SodaSpacing.sm,
                                  leading: SodaLayout.inset,
                                  bottom: SodaSpacing.sm,
                                  trailing: SodaLayout.inset))
        .accessibilityLabel("全部歌曲，共 \(liveSongs.count) 首")
    }

    private var searchSortBar: some View {
        HStack(spacing: SodaSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("在列表里搜索", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: SodaLayout.touchTarget)
            .background(Color.primary.opacity(0.045), in: Capsule())
            .overlay(Capsule().strokeBorder(
                Color.primary.opacity(0.06),
                lineWidth: SodaElevation.hairline))
            Menu {
                ForEach(SongListFilter.Sort.allCases) { option in
                    Button {
                        sort = option
                    } label: {
                        if sort == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                Label(sort == .original ? "排序" : sort.title,
                      systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: SodaLayout.touchTarget)
                    .background(Color.primary.opacity(0.045), in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        Color.primary.opacity(0.06),
                        lineWidth: SodaElevation.hairline))
            }
            .accessibilityLabel("排序方式，当前\(sort.title)")
        }
    }

    private func deleteRows(at offsets: IndexSet) {
        switch live {
        case .playlist(let id):
            library.removeFromPlaylist(id, at: offsets)
        case .liked:
            // Removing from 我喜欢 is unliking, by song identity.
            let songs = offsets.map { liveSongs[$0] }
            songs.forEach { library.toggleLike($0) }
        case .recent:
            library.removeRecent(at: offsets)
        case nil:
            break
        }
    }

    private func moveRows(from source: IndexSet, to destination: Int) {
        // Only an owned playlist has a stored order worth
        // rearranging; liked / recent order is by time.
        if case .playlist(let id) = live {
            library.moveInPlaylist(id, from: source, to: destination)
        }
    }

    private func batchDownload() {
        let pending = liveSongs.filter { song in
            song.localFile == nil && !library.downloads.contains { $0.id == song.id }
        }
        guard !pending.isEmpty else { message = "这个歌单已经全部下载过了"; return }
        downloading = true; downloadDone = 0; downloadTotal = pending.count
        Task {
            var failed = 0
            for song in pending {
                do { library.addDownload(try await player.download(song)) }
                catch { failed += 1 }
                downloadDone += 1
            }
            downloading = false
            message = failed == 0
                ? "全部下载完成，共 \(pending.count) 首"
                : "下载完成：成功 \(pending.count - failed) 首，失败 \(failed) 首，失败的可以单独重试"
        }
    }
}

struct DownloadsView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var body: some View {
        let downloading = player.downloadSongs.values.sorted { $0.id < $1.id }
        Group {
            if !downloading.isEmpty {
                List {
                    Section {
                        ForEach(downloading) { song in
                            SongRow(song: song, list: downloading)
                        }
                    } header: { SodaSectionHeader(title: "下载中", subtitle: "完成后自动进入本地").textCase(nil) }
                    .listRowBackground(Color.clear)
                    if !library.downloads.isEmpty {
                        Section {
                            ForEach(Array(library.downloads.enumerated()), id: \.offset) { _, song in
                                SongRow(song: song, list: library.downloads)
                            }
                            .onDelete { offsets in
                                let songs = offsets.map { library.downloads[$0] }
                                songs.forEach { library.deleteDownload($0) }
                            }
                        } header: { SodaSectionHeader(title: "已下载 / 本地", subtitle: "共 \(library.downloads.count) 首").textCase(nil) }
                        .listRowBackground(Color.clear)
                    }
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else if library.downloads.isEmpty {
                SodaEmptyState(title: "还没有本地歌曲", icon: "arrow.down.circle", message: "下载的歌和导入的音频都在这里，断网也能听。").frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(library.downloads.enumerated()), id: \.offset) { _, song in SongRow(song: song, list: library.downloads) }
                        .onDelete { offsets in
                            let songs = offsets.map { library.downloads[$0] }
                            songs.forEach { library.deleteDownload($0) }
                        }
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .themeBackground()
        .navigationTitle("已下载 / 本地")
    }
}

struct FavouriteArtistsView: View {
    @EnvironmentObject var library: Library
    var body: some View {
        Group {
            if library.favouriteArtists.isEmpty {
                SodaEmptyState(title: "还没有收藏歌手", icon: "person.crop.circle",
                               message: "在歌手页点「收藏歌手」，就会出现在这里。")
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(library.favouriteArtists) { artist in
                        NavigationLink { ArtistView(artist: artist) } label: {
                            HStack(spacing: 12) {
                                SodaArtwork(cover: artist.cover,
                                            size: SodaLayout.trackArtwork,
                                            circular: true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name)
                                        .font(.body.weight(.medium))
                                        .tracking(-0.2).lineLimit(1)
                                    Text(artist.alias ?? artist.detail)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }.padding(.vertical, 2)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        let artists = offsets.map { library.favouriteArtists[$0] }
                        artists.forEach { library.toggleFavouriteArtist($0) }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .themeBackground()
        .navigationTitle("收藏歌手")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FavouriteAlbumsView: View {
    @EnvironmentObject var library: Library
    var body: some View {
        Group {
            if library.favouriteAlbums.isEmpty {
                SodaEmptyState(title: "还没有收藏专辑", icon: "square.stack",
                               message: "在专辑页点「收藏专辑」，就会出现在这里。")
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(library.favouriteAlbums) { album in
                        NavigationLink { AlbumView(album: album) } label: {
                            HStack(spacing: 12) {
                                SodaArtwork(cover: album.cover,
                                            size: SodaLayout.trackArtwork)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(album.name)
                                        .font(.body.weight(.medium))
                                        .tracking(-0.2).lineLimit(1)
                                    Text(album.artist.isEmpty
                                         ? album.detail
                                         : "\(album.artist) · \(album.detail)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }.padding(.vertical, 2)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        let albums: [AlbumHit] = offsets.map { library.favouriteAlbums[$0] }
                        albums.forEach { library.toggleFavouriteAlbum($0) }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .themeBackground()
        .navigationTitle("收藏专辑")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ImportView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?
    @State private var imported: String?
    @State private var importTask: Task<Void, Never>?
    @State private var importGeneration = 0
    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴歌单链接或歌曲文本") {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                        .disabled(busy)
                        .accessibilityLabel("歌单链接或歌曲文本")
                    Text("支持主流音乐服务公开歌单链接；文本每行一首「歌名 - 歌手」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                SodaButton(title: busy ? "导入中…" : "一键导入",
                           icon: "square.and.arrow.down",
                           kind: .primary, isLoading: busy) {
                    guard !busy else { return }
                    importGeneration += 1
                    let generation = importGeneration
                    let sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    busy = true
                    message = nil
                    imported = nil
                    importTask?.cancel()
                    importTask = Task { @MainActor in
                        defer {
                            if generation == importGeneration {
                                busy = false
                                importTask = nil
                            }
                        }
                        do {
                            let playlist = try await SearchService.importPlaylist(sourceText)
                            guard !Task.isCancelled,
                                  generation == importGeneration else { return }
                            guard !playlist.songs.isEmpty else {
                                message = "没有导入到歌曲，请检查歌单链接或文本格式后重试。"
                                return
                            }
                            library.addPlaylist(playlist)
                            let dropped = playlist.importDropped ?? 0
                            imported = dropped > 0
                                ? "已导入「\(playlist.name)」\(playlist.songs.count) 首，有 \(dropped) 首没读进来。"
                                : "已导入「\(playlist.name)」\(playlist.songs.count) 首。"
                        } catch {
                            guard !Task.isCancelled,
                                  generation == importGeneration else { return }
                            message = error.localizedDescription
                        }
                    }
                }
                .disabled(busy || !SodaSearchField.isSearchable(text))
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .themeBackground()
            .navigationTitle("导入歌单")
            .interactiveDismissDisabled(busy)
            .onDisappear {
                importGeneration += 1
                importTask?.cancel()
                importTask = nil
                busy = false
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(busy ? "导入中…" : "取消") { dismiss() }
                        .disabled(busy)
                }
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
            .alert("导入完成", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
                Button("好") { imported = nil; dismiss() }
            } message: { Text(imported ?? "") }
        }
    }
}

// Mini player and player page follow Apple-mode layout values:
// mini 30pt cover / 12pt title / 44pt controls;
// player inset 24, controls width min(available-16, 420), metric scale
// clamped 0.95...1.15, scrubber 52, transport 82, volume 32, utility 50,
// gaps 24 / 36 / 4 (all scaled).

private struct MiniControlButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.62 : 1.0)
            .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                            kind: .press),
                       value: configuration.isPressed)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var themeStore = ThemeStore.shared
    let open: () -> Void
    var inline = false
    @State private var dragOffset: CGSize = .zero
    var body: some View {
        if let song = player.current {
            content(song)
        }
    }
    @ViewBuilder private func content(_ song: Song) -> some View {
        if #available(iOS 26.0, *) {
            // System accessory owns the glass surface; no own background.
            bar(song, inline: inline)
        } else {
            bar(song, inline: false)
                .background {
                    RoundedRectangle(cornerRadius: SodaRadius.sheet,
                                     style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: SodaRadius.sheet,
                                     style: .continuous)
                        .fill(themeStore.palette.accentSoft.opacity(0.55))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: SodaRadius.sheet,
                                     style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09),
                                      lineWidth: SodaElevation.hairline)
                }
                .shadow(color: .black.opacity(
                            SodaElevation.floatingShadowOpacity),
                        radius: SodaElevation.floatingShadowRadius,
                        y: SodaElevation.floatingShadowY)
                .padding(.horizontal, 12)
        }
    }
    private func bar(_ song: Song, inline: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 8) {
                    SodaArtwork(cover: song.cover,
                                size: inline ? 30 : 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name)
                            .font(inline ? .caption2.weight(.semibold)
                                         : .system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(player.isLoading ? "加载中…" : song.artist)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.name)，\(song.artist)")
            .accessibilityHint("打开正在播放")
            if !inline {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("上一首")
            }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().progressViewStyle(.circular)
                            .tint(.primary).controlSize(.small)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(MiniControlButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !inline {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .offset(dragOffset)
        .scaleEffect(dragOffset.height < -8 && !reduceMotion
                     ? 1.02 : 1)
        .simultaneousGesture(DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard !reduceMotion else { return }
                // The bar rides with the finger (rubber-banded)
                // so the expand feels grabbed, not triggered.
                dragOffset = CGSize(
                    width: SodaMotion.rubberBand(
                        value.translation.width, limit: 56),
                    height: value.translation.height < 0
                        ? SodaMotion.rubberBand(
                            value.translation.height, limit: 56)
                        : SodaMotion.rubberBand(
                            value.translation.height, limit: 12))
            }
            .onEnded { value in
            withAnimation(SodaMotion.interactiveSpring(
                reduceMotion: reduceMotion)) {
                dragOffset = .zero
            }
            // Up opens the player (28pt, or 72pt predicted,
            // like HAoMusic; not under Reduce Motion); a
            // clear sideways swipe steps the queue without
            // opening anything.
            if !reduceMotion,
               SodaDragMetrics.shouldExpand(
                   translation: value.translation.height,
                   predicted: value.predictedEndTranslation.height),
               abs(value.translation.height) > abs(value.translation.width) {
                open()
            } else if value.translation.width < -56,
                      abs(value.translation.width) > abs(value.translation.height) {
                player.next()
            } else if value.translation.width > 56,
                      abs(value.translation.width) > abs(value.translation.height) {
                player.previous()
            }
            })
        .accessibilityAction(named: "下一首") { player.next() }
        .accessibilityAction(named: "上一首") { player.previous() }
    }
}


/// Artist info sheet, opened by the hero i button and
/// closed by the glass X or a swipe down: portrait at the
/// top melting into a blurred backdrop, then the name,
/// genre and biography in white, left aligned. Rows with
/// no real data are omitted, never invented.
struct ArtistInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let cover: String?
    var genre: String? = nil
    var bio: String? = nil
    var songCount: Int = 0

    var body: some View {
        GeometryReader { geo in
            // The portrait gets a fixed height. An
            // unconstrained fill image here stretched to
            // the full sheet, pushing the name, biography
            // and close button off screen.
            let photoHeight = min(440, geo.size.width * 1.12)
            ZStack(alignment: .topLeading) {
                CoverImage(cover: cover, large: true)
                    .frame(width: geo.size.width,
                           height: geo.size.height)
                    .clipped()
                    .blur(radius: 60)
                    .overlay(Color.black.opacity(0.45))
                    .accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        CoverImage(cover: cover, large: true)
                            .frame(width: geo.size.width,
                                   height: photoHeight)
                            .clipped()
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .black, location: 0),
                                        .init(color: .black, location: 0.72),
                                        .init(color: .clear, location: 1),
                                    ],
                                    startPoint: .top, endPoint: .bottom)
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(name)
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white)
                                .accessibilityAddTraits(.isHeader)
                            if let genre, !genre.isEmpty {
                                Text("类型")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.65))
                                    .padding(.top, 22)
                                Text(genre)
                                    .font(.body)
                                    .foregroundStyle(.white)
                                    .padding(.top, 4)
                            }
                            if let bio, !bio.isEmpty {
                                Text("简介")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.top, 30)
                                Text(bio)
                                    .font(.body)
                                    .lineSpacing(6)
                                    .foregroundStyle(.white.opacity(0.92))
                                    .fixedSize(horizontal: false,
                                               vertical: true)
                                    .padding(.top, 12)
                            } else if songCount > 0 {
                                Text("歌曲 \(songCount) 首")
                                    .font(.body)
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.top, 22)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, -64)
                        .padding(.bottom, 48)
                    }
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.35),
                            lineWidth: SodaElevation.hairline))
                        .contentShape(Circle())
                }
                .buttonStyle(SodaPressButtonStyle())
                .accessibilityLabel("关闭")
                .padding(.leading, 16)
                .padding(.top, 16)
                .zIndex(2)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.black)
    }
}
