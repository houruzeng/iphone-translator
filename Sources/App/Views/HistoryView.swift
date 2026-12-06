import SwiftUI
import UIKit

struct HistoryView: View {
    @EnvironmentObject var appState: AppState
    @State private var searchText = ""
    @State private var expandedIDs: Set<UUID> = []

    private var filteredEntries: [TranslationEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return appState.history }
        return appState.history.filter {
            $0.translatedText.localizedCaseInsensitiveContains(query) ||
            $0.originalText.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredEntries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("目前還沒有翻譯紀錄")
                            .font(.headline)
                        Text("開啟螢幕廣播後，滑過的貼文與影片翻譯都會自動存在這裡，方便隨時回看或複製。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(filteredEntries) { entry in
                            historyRow(entry)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("翻譯紀錄")
            .searchable(text: $searchText, prompt: "搜尋中文譯文或原文")
            .toolbar {
                if !appState.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空", role: .destructive) {
                            appState.clearHistory()
                        }
                    }
                }
            }
        }
    }

    private func historyRow(_ entry: TranslationEntry) -> some View {
        let isExpanded = expandedIDs.contains(entry.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    entry.sourceKind.badgeText,
                    systemImage: entry.sourceKind == .videoAudio ? "waveform" : "doc.text"
                )
                .font(.caption2.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(entry.sourceKind == .videoAudio ? Color.purple.opacity(0.15) : Color.blue.opacity(0.15))
                .foregroundStyle(entry.sourceKind == .videoAudio ? .purple : .blue)
                .clipShape(Capsule())

                Text(entry.engineBadge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                Text(entry.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(entry.translatedText)
                .font(.body.weight(.medium))
                .textSelection(.enabled)

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text("原文")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Text(entry.originalText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 16) {
                Button {
                    if isExpanded {
                        expandedIDs.remove(entry.id)
                    } else {
                        expandedIDs.insert(entry.id)
                    }
                } label: {
                    Label(isExpanded ? "隱藏原文" : "查看原文", systemImage: isExpanded ? "eye.slash" : "eye")
                        .font(.caption)
                }
                .buttonStyle(.borderless)

                Button {
                    UIPasteboard.general.string = entry.translatedText
                } label: {
                    Label("複製中文", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }
}
