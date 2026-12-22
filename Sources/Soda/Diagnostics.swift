import Foundation
import SwiftUI

/// Lightweight, redacted failure log for the diagnostics page.
/// Entries keep only a category, a short sanitized message and a
/// time. URLs, query strings and long token-like runs are stripped
/// before anything is stored, so a copied report never carries a
/// signed playback address or a credential.
struct SodaDiagnosticEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var category: String
    var message: String
}

@MainActor
final class SodaDiagnostics: ObservableObject {
    static let shared = SodaDiagnostics()
    @Published private(set) var entries: [SodaDiagnosticEntry] = []
    private let defaultsKey = "soda.diagnostics.v1"
    private let limit = 50

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([SodaDiagnosticEntry].self, from: data) {
            entries = Array(saved.prefix(limit))
        }
    }

    func record(category: String, message: String) {
        let clean = Self.sanitized(message)
        guard !clean.isEmpty else { return }
        if entries.first?.category == category, entries.first?.message == clean {
            return
        }
        entries.insert(SodaDiagnosticEntry(date: Date(), category: category, message: clean), at: 0)
        entries = Array(entries.prefix(limit))
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    var reportText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        var lines = ["Soda 诊断报告", "版本 \(version) (\(build))",
                     "线路配置 v\(NativeSourceConfig.current.version)", ""]
        if entries.isEmpty {
            lines.append("最近没有记录到失败。")
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm:ss"
            for entry in entries {
                lines.append("\(formatter.string(from: entry.date)) [\(entry.category)] \(entry.message)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Strip anything that could identify a signed address or a
    /// credential: full URLs, query strings, and long opaque runs.
    nonisolated static func sanitized(_ raw: String) -> String {
        var text = raw
        let patterns = [
            #"https?://\S+"#,
            #"\?\S+"#,
            #"[A-Za-z0-9+/=_-]{32,}"#,
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "[已隐藏]",
                                             options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 160 { text = String(text.prefix(160)) + "…" }
        return text
    }
}

struct DiagnosticsView: View {
    @ObservedObject private var diagnostics = SodaDiagnostics.shared
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Text("这里只记失败类型和时间，不记播放地址、账号或搜索词。复制前已经自动隐藏敏感内容。")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    UIPasteboard.general.string = diagnostics.reportText
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制诊断信息", systemImage: "doc.on.doc")
                        .frame(minHeight: SodaLayout.touchTarget)
                }
                if !diagnostics.entries.isEmpty {
                    Button(role: .destructive) {
                        diagnostics.clear()
                        copied = false
                    } label: {
                        Label("清空记录", systemImage: "trash")
                            .frame(minHeight: SodaLayout.touchTarget)
                    }
                }
            }
            Section("最近失败") {
                if diagnostics.entries.isEmpty {
                    Text("最近没有记录到失败。").foregroundStyle(.secondary)
                } else {
                    ForEach(diagnostics.entries) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(entry.category).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(entry.date.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(entry.message)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("反馈与诊断")
        .navigationBarTitleDisplayMode(.inline)
    }
}
