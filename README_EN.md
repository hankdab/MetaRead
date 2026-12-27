# MetaRead (元阅)

<p align="center">
  <img src="Sources/NovelReaderApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" alt="MetaRead" width="80" />
</p>

<p align="center">
  <b>A reader for your personal library</b><br/>
  Source available · <a href="./LICENSE">MITNC-1.0</a><br/>
  iOS · iPadOS · macOS · tvOS · Android · HarmonyOS
</p>

<p align="center">
  <a href="#apple-platform-features">Features</a> •
  <a href="#getting-started">Getting Started</a> •
  <a href="#acknowledgements">Acknowledgements</a> •
  <a href="#license">License</a>
</p>

<p align="center">
  <a href="./README.md">中文</a>
</p>

---

## About

<p align="center">
  <img src="docs/screenshots/v0.2.2/mac/01-Shelf.png" width="49%" alt="Mac bookshelf" />
  <img src="docs/screenshots/v0.2.2/mac/02-Reader.png" width="49%" alt="Side-by-side reading on Mac" />
</p>

The Mac App Store build runs in a sandbox. To copy books from the standalone Mac app, quit that app, open Settings → Backup → 从旧版 Mac 迁入图书 and choose `~/Library/Application Support/NovelReaderApp`. This adds local TXT, EPUB, PDF and comic books with their reading progress and skips duplicate IDs and any PDFs or comics with missing originals. Your old library stays intact. Add network books, servers, credentials and custom fonts separately. The standalone app continues to use the original library.

For the store variant only, pass `-xcconfig Config/MacAppStore.xcconfig` to the NovelReader-macOS scheme. This build requests permission before sending selected text to each provider. You can revoke permission in Settings. [Privacy information in Chinese](./PRIVACY.md)

**MetaRead (元阅)** derives each book's spine from its cover. Tap a cover or the book icon to resume reading. The icon fills with white as you read. The native iPhone, iPad and Mac apps support local TXT, EPUB, PDF, CBZ and image ZIP files, [Legado Reader Server](https://github.com/hectorqin/reader), WebDAV and configurable book sources. Apple TV has its own server client.

The [Android](./Android/YuanYueAndroid/README.md) and [HarmonyOS](./HarmonyOS/YuanYueHarmony/README.md) phone apps share an [offline reader](./MobileReader/README.md) for TXT and EPUB files. Each device keeps its own reading progress. You can configure your own server in a separate view.

Source code is available here for mainland China. The iOS app is also on the [App Store](https://apps.apple.com/app/id6766032127) in supported regions.

This project's server API protocol is inspired by **[hectorqin/reader](https://github.com/hectorqin/reader)** (Legado Reader Server). Special thanks to that project and its community.

## Bookshelf

<p align="center">
  <img src="docs/screenshots/v0.2.1/binding.png" width="100%" alt="Three book spines with colors drawn from their covers" />
</p>

<p align="center">
  <img src="docs/screenshots/v0.2.1/duo-0.png" width="39%" alt="iPhone Duo outer display with a black icon for an unread book" />
  <img src="docs/screenshots/v0.2.1/phone-50.png" width="28%" alt="A half-white icon at 50% on a phone" />
  <img src="docs/screenshots/v0.2.1/phone-100.png" width="28%" alt="A white icon for a finished book on a phone" />
</p>

<p align="center"><em>The book icon starts black on the iPhone Duo outer display. The next two phone views show 50% and 100% progress.</em></p>

## v0.2.2 · Translate and search selected text

<p align="center">
  <img src="docs/screenshots/v0.2.2/txt-menu.png" width="31%" alt="Selection menu with provider names" />
  <img src="docs/screenshots/v0.2.2/txt-result.png" width="31%" alt="Translation and selected text" />
  <img src="docs/screenshots/v0.2.2/epub-result.png" width="31%" alt="Search sources in dark mode" />
</p>

<p align="center"><em>iPhone simulator screenshots using sample books and simulated API responses.</em></p>

On iPhone, iPad, or Mac, choose OpenAI or DeepSeek in Settings → Translation and Web Search. Save your own API key and choose the target language. The default is Simplified Chinese. Each provider has a separate local Keychain entry and an editable model name. API calls may incur charges. A ChatGPT subscription does not include OpenAI API usage.

Select text in a chapter or a searchable PDF, then choose Translate or Search from the menu. A selection alone sends nothing. Tapping an action or retry sends up to 4,000 selected characters and the required request parameters to the named provider. OpenAI returns a response with linked citations. DeepSeek returns linked search results and snippets directly from its search API. The app never switches providers automatically.

### Bilingual PDF pages (development build)

<p align="center">
  <img src="docs/screenshots/pdf-science/scan.png" width="49%" alt="Side-by-side translation of a scanned page" />
  <img src="docs/screenshots/pdf-science/formula.png" width="49%" alt="Long-press explanation of the Gaussian integral" />
</p>

<p align="center"><em>Mac development build with an original sample PDF, on-device OCR, and simulated translations and formula explanations.</em></p>

Tap the center of a PDF page, choose **双语** (Bilingual), then **翻译本页** (Translate this page). Wide windows show the original page and its translation side by side with shared zoom and pan. Compact windows let you switch between the two. The translated view places text inside the original text boxes. Interlinear mode uses existing blank space below each line. If a translation cannot fit safely, tap the original text to read it. The source PDF stays unchanged.

Swipe left to advance and right to go back. In two-page mode, each swipe turns a full spread, with the cover on its own. In bilingual mode, swipe either pane to move both views one page, or use the arrows below. On Mac, swipe with two fingers on the trackpad. When zoomed in, drag to pan both views together. Double-tap to fit the page again.

Only an explicit page request sends that page’s eligible text and line IDs to the selected provider. The PDF, images and page coordinates stay on the device. Each page can require up to four billable requests. Turning pages or switching views does not send anything. The reader keeps the last six results in memory. On pages without a text layer, Apple Vision runs OCR on the device. Rotated, copy-restricted and oversized pages are unsupported. Low-confidence text and complex backgrounds may be skipped. Check tables and equations against the original.

Hold an equation in the original or bilingual view to preview the selected region. Move or resize the crop to include all limits and indices. Confirm either the crop for a vision model or corrected text for a text model. No formula request is sent by a long press alone. The explanation covers meaning, variables and derivation. Verify it against the source.

OpenAI, DeepSeek, Ollama and Strata are available in assistant settings. Use the Ollama default http://127.0.0.1:11434/v1 on the same computer, or the Strata Terminal address, typically http://127.0.0.1:8080/v1. On a phone, use the authorized computer’s private IPv4 or .local address and port. LAN HTTP exposes request contents and cannot carry an API key. Use trusted HTTPS for authenticated LAN access. Save the address, then load available models from /v1/models or enter a model ID manually. Local inference uses /v1/chat/completions. Choose a vision model to send crops. Keys are separate for each provider and endpoint. Local selections offer translation and explanation without web search or automatic cloud fallback. Verify the server itself runs locally.

## Manga and webtoons (Apple development builds)

<p align="center">
  <img src="docs/screenshots/v0.2.3/duo.png" width="32%" alt="A full page on the Duo cover display" />
  <img src="docs/screenshots/v0.2.3/spread.png" width="62%" alt="Right-to-left spread with page two on the right" />
</p>

<p align="center"><em>The Paper Boat, an original sample shown in the Duo and iPad simulators.</em></p>

Comics and PDFs use the full width of the Duo cover display. Tap the center to show floating controls without changing the page scale.

Tap **+** on the shelf to import a CBZ or image ZIP file. You can also import from WebDAV. The first image becomes the cover. Folders and filenames sort numerically, so 2 comes before 10.

- Tap the center, then tap **左起** to switch to right-to-left reading. Swipe right to advance in this mode. Wide displays show the cover alone, then pairs in reading order. Use **单页** for one page at a time. Double-tap or pinch to zoom, then drag to pan.
- Tap **滚动** for a continuous vertical strip or **翻页** to switch back. A first image taller than 2.6 times its width starts in strip mode. Each book remembers its view, direction, spread preference and position within the image.
- Use **目录** for thumbnails or **进度** to seek. On Mac, use the arrow keys or a trackpad to turn pages.

Ordinary single-volume ZIP archives can contain JPEG, PNG, WebP, HEIC, HEIF, GIF (first frame) and BMP files. Split images larger than 32 MiB or 64 megapixels into numbered segments. Encrypted archives, ZIP64, CBR and RAR are unsupported.

## Apple platform features

- **Immersive Reading** — Adjustable font size, line height, paragraph spacing, bold weight, and multiple themes
- **Reader Server Sync** — Connect to a Legado server to auto-sync your bookshelf
- **Local Import** — TXT files with smart chapter splitting, EPUB, PDF and image archives
- **Book Sources** — Configurable rules with CSS selectors, XPath, JSONPath, and JavaScript
- **NAS Browsing** — WebDAV file browser with Bonjour/mDNS discovery
- **Background Downloads** — Chapter-level caching for offline reading, survives app restart
- **Cross-platform** — Native SwiftUI on iPhone, iPad, and Mac with adaptive layouts
- **Data Safety** — SQLite persistence, FTS full-text search, Keychain password storage, backup/restore

## Getting Started

### Android and HarmonyOS phones

Run `python3 MobileReader/prepare.py` from the repository root after cloning. This stages the shared files and creates an unsigned HarmonyOS build profile if one does not exist. For Android, use SDK 35, a full JDK 17 or 21 and Gradle 8.9. For HarmonyOS, use DevEco Studio and your own signing configuration for physical devices. See the [build and test guide](./MobileReader/README.md).

### Apple requirements

- Xcode with your own development team for device builds
- iOS 17+ / macOS 14+
- Swift 6.2+ for the Swift package

### Build & Run

```bash
git clone https://github.com/hankdab/MetaRead.git
cd MetaRead
swift build
swift test

# Regenerate the project with XcodeGen before opening it
bash scripts/generate-xcode.sh
open NovelReader.xcodeproj
```

### Connect to a Reader Server

1. Deploy [Legado Reader Server](https://github.com/hectorqin/reader)
2. Open MetaRead, follow the setup guide to enter your server IP and port
3. Your bookshelf will sync automatically

## Project Structure

```
Sources/NovelReaderApp
├── App/          # App entry, root view
├── Core/         # Models, AppStore, service engine
├── Views/        # UI views
│   ├── Discover/   # Book discovery
│   ├── Downloads/  # Download manager
│   ├── NAS/        # NAS file browser
│   ├── Reader/     # Reader view
│   ├── Settings/   # Settings
│   ├── Shared/     # Shared components
│   └── Shelf/      # Bookshelf
└── Resources/    # Assets
```

## Acknowledgements

- **[hectorqin/reader](https://github.com/hectorqin/reader)** — Legado Reader Server, whose API protocol this project is built upon
- **[gedoor/legado](https://github.com/gedoor/legado)** — Legado Android client, the original source of book source rule formats

## License

MetaRead's own code is available under [MIT + NO CLAUDE (MITNC-1.0)](./LICENSE). Section 2 excludes Anthropic, its affiliates and the other parties and systems it defines. Other users may use, modify, distribute and sell the software subject to the license terms. Redistributions must preserve the required notices and the Section 2 restrictions.

Copies previously released under the [MIT License](https://github.com/hankdab/MetaRead/blob/a7704480e687ceaeb9a1297ccb3071037fb7251c/LICENSE) retain those terms. The bundled [fonts](./Sources/NovelReaderApp/Resources/Fonts/README.md) use SIL OFL 1.1. The phone reader includes the [MIT notice for fflate](./MobileReader/web/vendor/fflate.LICENSE).
