import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            MainDashboardView(openSettings: { selectedTab = 2 })
                .tabItem {
                    Label("即時翻譯", systemImage: "captions.bubble.fill")
                }
                .tag(0)

            HistoryView()
                .tabItem {
                    Label("紀錄", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)

            SettingsView()
                .tabItem {
                    Label("免費設定", systemImage: "slider.horizontal.3")
                }
                .tag(2)
        }
    }
}

private struct MainDashboardView: View {
    @EnvironmentObject var appState: AppState
    let openSettings: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusHeaderCard
                    pipPreviewCard
                    primaryActionButtons
                    quickControlsCard
                    if appState.settings.effectiveProvider == .zeroKeyFree {
                        upgradeToFreeAIBanner
                    }
                    pipGestureGuideCard
                }
                .padding()
            }
            .navigationTitle("社群即時翻譯")
            .background(Color(.systemGroupedBackground))
        }
    }

    // MARK: - 狀態列

    private var statusHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                statusPill(
                    title: appState.isBroadcasting ? "螢幕廣播中" : "未開始廣播",
                    active: appState.isBroadcasting,
                    activeColor: .green
                )
                statusPill(
                    title: appState.isPiPActive ? "懸浮字幕開啟" : "懸浮字幕待機",
                    active: appState.isPiPActive,
                    activeColor: .blue
                )
                Spacer()
                Text(appState.settings.effectiveProvider.shortBadge)
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.15))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
            }

            if let msg = appState.statusBannerMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func statusPill(title: String, active: Bool, activeColor: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? activeColor : Color.gray.opacity(0.5))
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background((active ? activeColor : Color.gray).opacity(0.14))
        .clipShape(Capsule())
    }

    // MARK: - 畫中畫即時預覽（同時負責掛載 AVSampleBufferDisplayLayer）

    private var pipPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("懸浮字幕條預覽")
                    .font(.subheadline.bold())
                Spacer()
                if appState.isTranslating {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            PiPPreviewViewRepresentable(previewView: appState.pipController.previewView)
                .frame(height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 兩步驟啟動按鈕

    private var primaryActionButtons: some View {
        VStack(spacing: 12) {
            // 步驟 1：啟動系統螢幕廣播
            ZStack {
                HStack(spacing: 10) {
                    Image(systemName: appState.isBroadcasting ? "record.circle.fill" : "dot.radiowaves.left.and.right")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.isBroadcasting ? "步驟 1：螢幕廣播運作中（點此停止）" : "步驟 1：啟動螢幕廣播（抓社群文字＋影片聲）")
                            .font(.subheadline.bold())
                        Text("點開後請按「開始廣播」，即可自動擷取所有社群 App")
                            .font(.caption2)
                            .opacity(0.85)
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(appState.isBroadcasting ? Color.red : Color.blue)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                // 透明覆蓋系統 RPSystemBroadcastPickerView，確保點任何位置都能直接叫出系統廣播面板
                BroadcastPickerRepresentable {
                    appState.prepareForBroadcast()
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .frame(height: 64)

            // 步驟 2：啟動畫中畫懸浮字幕
            Button {
                if appState.isPiPActive {
                    appState.stopPiP()
                } else {
                    appState.startPiP()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: appState.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.isPiPActive ? "步驟 2：關閉畫中畫字幕條" : "步驟 2：開啟畫中畫懸浮字幕條")
                            .font(.subheadline.bold())
                        Text("開啟後直接滑回 IG / TikTok / X / Threads，單畫面看翻譯")
                            .font(.caption2)
                            .opacity(0.85)
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(appState.isPiPActive ? Color.orange : Color.indigo)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    // MARK: - 快速控制列

    private var quickControlsCard: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("翻譯來源模式")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Picker("翻譯模式", selection: $appState.settings.captureMode) {
                    Text("全自動").tag(CaptureMode.autoBoth)
                    Text("僅影片語音").tag(CaptureMode.videoAudioOnly)
                    Text("僅畫面文字").tag(CaptureMode.screenTextOnly)
                }
                .pickerStyle(.segmented)
            }

            Divider()

            Toggle(isOn: $appState.showOriginal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("一鍵顯示原文對照")
                        .font(.subheadline.weight(.semibold))
                    Text("在社群 App 裡點懸浮窗的 ▶/⏸ 也能瞬間切換")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                appState.triggerForceReTranslate()
            } label: {
                Label("立即重新翻譯當前畫面", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 免費升級 AI 自然中文提示卡

    private var upgradeToFreeAIBanner: some View {
        Button(action: openSettings) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("想要翻成「像台灣人說話一樣自然」的句子？")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    Text("目前為免 Key 直譯模式。點此花 1 分鐘貼上「免費 Google Gemini Key」（完全免費免綁卡），馬上解鎖社群白話翻譯＋自動聽懂所有語言影片！")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(14)
            .background(Color.orange.opacity(0.10))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    // MARK: - 單畫面懸浮窗快捷鍵說明

    private var pipGestureGuideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("在社群畫面裡操作懸浮字幕條", systemImage: "hand.tap.fill")
                .font(.subheadline.bold())

            guideRow(icon: "playpause.fill", title: "點一下 ▶ / ⏸", desc: "一鍵切換「只看白話中文」↔「顯示原文對照」")
            guideRow(icon: "goforward.15", title: "點一下快轉 ⏩", desc: "強制立刻重新掃描並翻譯當前畫面")
            guideRow(icon: "gobackward.15", title: "點一下倒轉 ⏪", desc: "快速切換模式（全自動 → 影片語音 → 畫面文字）")
            guideRow(icon: "arrow.up.and.down.and.arrow.left.and.right", title: "拖曳 / 雙指縮放", desc: "自由移到不擋貼文的位置，或拖到螢幕側邊暫時收合")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func guideRow(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .frame(width: 22)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.bold())
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
