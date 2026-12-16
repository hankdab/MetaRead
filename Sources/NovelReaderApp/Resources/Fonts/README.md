# Bundled Reading Fonts

Original, unmodified font binaries. The following fonts are distributed under SIL OFL 1.1. The full upstream copyright and license notices are included beside the files.

- LXGWWenKaiLite-Regular.ttf: LXGW WenKai Lite v1.530, https://github.com/lxgw/LxgwWenKai-Lite/releases/tag/v1.530. License: WenKai-OFL.txt.
- ZhuqueFangsong-Regular.ttf: Zhuque Fangsong v0.212 (upstream technical preview), https://github.com/TrionesType/zhuque/releases/tag/v0.212. License: Zhuque-OFL.txt.
- SourceHanSerifCN-Medium.otf: [Source Han Serif, Simplified Chinese subset](https://github.com/adobe-fonts/source-han-serif/blob/release/SubsetOTF/CN/SourceHanSerifCN-Medium.otf) from Adobe (Git blob `91f329ebf1bc6403da34ebfe4586ee5a4235c061`). License: SourceHanSerif-OFL.txt. Used for Chinese lettering on the shelf and offered as an optional reading font.

They are registered for the app process before restoring the reader theme, on both iOS and macOS. Fonts do not require a network connection. Characters outside their coverage use the platform's fallback fonts. Imported TTF/OTF files are identified using their internal font descriptors rather than their filenames.

## User-imported fonts

User-supplied proprietary fonts are not bundled. Users can import their own licensed TTF/OTF files from the font picker on iPhone, iPad, and Mac. Files are copied to the app's local Documents/Fonts directory and registered for this app process, including on subsequent launches. Importing a font does not grant a license to use or redistribute it. The user's original file is never modified. Reimporting the same PostScript identity reuses the existing local copy.
