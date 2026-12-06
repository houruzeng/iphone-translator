# iPhone 社群即時翻譯（完全免費・單畫面・影片語音＋貼文全支援）

專為 iPhone 打造的**免費、免上架 App Store、免架設伺服器**單畫面即時翻譯 App。
開啟一次螢幕廣播與畫中畫字幕條後，直接回到你原本的 **Instagram、TikTok、Threads、X (Twitter)、YouTube、Reddit、Facebook** 等任何社群 App，就能在單一畫面上看懂所有外語貼文與影片！

---

## 核心特色

- **完全免費（$0）**：免付費蘋果開發者帳號、免買 Mac、免租伺服器、免綁信用卡。
- **單一畫面不切視窗**：透過 iOS 畫中畫（PiP）在社群畫面角落浮出可自由拖動的字幕條。
- **所有原生社群 App 都能翻**：支援貼文、留言、梗圖文字（iPhone 本機免費 Vision OCR）與**無字幕影片聲音即時翻譯**（ReplayKit 擷取 App 音訊＋智慧停頓斷句）。
- **翻成「你看得懂的自然中文」**：串接免費 **Google Gemini API**（或 **Groq API**），把外語社群俚語、縮寫和網路梗轉成台灣人平常講話的自然繁體中文；若未填 Key 也內建「免設定免費模式」開箱即用。
- **一鍵顯示原文**：在滑社群時，點一下懸浮字幕條的 **▶ / ⏸** 按鈕，立刻在「只看白話中文」↔「中文＋原文對照」之間切換。

---

## Windows 免費打包 `.ipa` 與安裝到 iPhone（免 Mac）

### 步驟 1：用 GitHub Actions 免費編譯 `.ipa`
1. 在 [GitHub](https://github.com/new) 建立一個免費倉庫（Public 倉庫享有無限免費編譯時數；Private 倉庫每月免費 2000 分鐘）。
2. 把這個資料夾的所有檔案上傳（push）到你的 GitHub 倉庫。
3. 打開倉庫上方的 **Actions** 分頁 → 點選 **Build Unsigned iOS IPA** → 等待約 3～5 分鐘編譯完成。
4. 滑到頁面最下方的 **Artifacts**，下載 **`SocialLiveTranslator-iOS-IPA`**，解壓縮即可取得 **`SocialLiveTranslator.ipa`**。

### 步驟 2：在 Windows 免費安裝到 iPhone
使用免費的 Windows 側載工具 **[Sideloadly](https://sideloadly.io/)**（或 **SideStore / AltStore**）：
1. 用傳輸線把 iPhone 接到 Windows 電腦（並安裝 iTunes / Apple Devices 驅動）。
2. 開啟 **Sideloadly**，把下載好的 `SocialLiveTranslator.ipa` 拖進去。
3. 輸入你的免費 Apple ID，按下 **Start** 等待安裝完成。
4. 在 iPhone 上打開：**設定 → 一般 → VPN 與裝置管理** → 點選你的 Apple ID → 按下 **信任**。
5. （iOS 16+ 首次側載）若提示需要開發者模式，請至 **設定 → 隱私權與安全性 → 開發者模式** 開啟並重開機。

> 免費 Apple ID 側載的 App 每 7 天需重新簽署一次；若改用 **SideStore** 則可在 iPhone 上連 Wi-Fi 直接免電腦自動續簽。

---

## 1 分鐘升級「自然白話中文＋全語言影片聽譯」（免費免綁卡）

App 裝好後即可用內建的「免 Key 模式」直接測試；強烈建議花 1 分鐘申請免費的 **Google Gemini API Key**，翻譯品質會從「機翻直譯」大幅升級為「台灣口語自然中文」，而且影片語音不限語言（英/日/韓/西/法等）全部自動聽懂：

1. 用 Google 帳號登入 [Google AI Studio](https://aistudio.google.com/apikey)。
2. 點擊 **Create API key**（免綁信用卡、完全免費）。
3. 複製產生的 Key（`AIza...` 開頭）。
4. 打開 iPhone 上的 **社群即時翻譯 → 免費設定**，引擎選擇 **Google Gemini（免費 Key・最推）**，貼上 Key 後點「立即測試翻譯」即可！

*(也支援 **Groq 免費 API Key**：於 [console.groq.com/keys](https://console.groq.com/keys) 免費申請，使用 Whisper + Llama 3.3 翻譯同樣完全免費免綁卡。)*

---

## 日常使用方式（兩步驟開始）

1. 打開 **社群即時翻譯**，點 **步驟 1：啟動螢幕廣播** → 在系統彈窗按下 **開始廣播**。
2. 點 **步驟 2：開啟畫中畫懸浮字幕條**。
3. 直接滑回桌面打開 IG / TikTok / Threads / X / YouTube，字幕條會自動跟隨：
   - **點一下字幕條的 ▶ / ⏸**：一鍵顯示／隱藏原文對照
   - **點一下快轉 ⏩**：強制立刻重新掃描並翻譯當前畫面
   - **點一下倒轉 ⏪**：快速切換模式（全自動 → 僅影片語音 → 僅畫面文字）
   - **雙指縮放／拖曳**：調整大小與位置，滑到螢幕邊緣可暫時藏起來
