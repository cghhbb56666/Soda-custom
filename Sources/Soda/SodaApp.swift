import SwiftUI
import UIKit

@main
struct SodaApp: App {
    init() {
        // No top bar anywhere in the app: the navigation
        // bar is transparent and its inline title hidden on
        // every page, so only the floating icons (back,
        // search, menu) show. Page identity lives in the
        // in-content header; large titles stay.
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [
            .foregroundColor: UIColor.clear,
        ]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }
    @UIApplicationDelegateAdaptor(SodaApplicationDelegate.self) private var applicationDelegate
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @State private var pendingLineVersion: Int?
    @State private var lineUpdateMessage: String?
    var body: some Scene {
        WindowGroup {
            ThemedRoot {
                #if DEBUG
                if let style = ScreenshotMode.lyricsStyle {
                    ScreenshotModeView(style: style)
                } else if let page = ScreenshotMode.page {
                    ScreenshotPageView(page: page)
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }
                .environmentObject(library)
                .environmentObject(player)
                .alert("线路有更新", isPresented: Binding(
                    get: { pendingLineVersion != nil },
                    set: { if !$0 { pendingLineVersion = nil } })) {
                    Button("立即更新") {
                        Task {
                            do {
                                let update = try await NativeSourceProvider
                                    .refreshConfiguration()
                                lineUpdateMessage =
                                    "线路配置已更新到 v\(update.config.version)"
                            } catch {
                                lineUpdateMessage =
                                    "更新失败：\(error.localizedDescription)"
                            }
                        }
                    }
                    Button("稍后", role: .cancel) {
                        if let version = pendingLineVersion {
                            UserDefaults.standard.set(
                                version,
                                forKey: "nativeSource.dismissedVersion")
                        }
                    }
                } message: {
                    Text("新的线路配置 v\(pendingLineVersion ?? 0) 已发布，很多歌播不了时更新一下就能恢复。")
                }
                .alert("线路配置", isPresented: Binding(
                    get: { lineUpdateMessage != nil },
                    set: { if !$0 { lineUpdateMessage = nil } })) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(lineUpdateMessage ?? "")
                }
                .onAppear {
                    player.onPlay = { [weak library] song in library?.addRecent(song) }
                    SodaPluginRegistry.shared.loadIfNeeded()
                    // Check on every launch so a freshly published
                    // line configuration prompts right away.
                    Task {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        let defaults = UserDefaults.standard
                        guard let version = await NativeSourceProvider
                                .availableConfigurationVersion(),
                              version != defaults.integer(
                                forKey: "nativeSource.dismissedVersion")
                        else { return }
                        pendingLineVersion = version
                    }
                }
        }
    }
}
