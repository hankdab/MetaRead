# 元阅普通手机版

Android 与 HarmonyOS 工程各自使用原生文件选择器和系统返回键，本地书架与阅读器共用离线网页。两个工程的应用标识均为 `com.cyberzen.yuanyue`，各自沿用原版本号序列。

## 使用

- 打开应用后点“＋”，从手机导入 TXT 或 EPUB。可一次选择多本。相同文件再次导入保留原进度。
- 左右滑动书架、点书脊或用箭头切书。点封面或书形图标阅读。图标从左向右逐渐变白。读完末章可点“读完本书”。
- “…”可查看目录、简介、调整阅读状态，或移除本地副本。删除前会再次确认。
- 正文页右上角可切换章节、字号、行距和纸色。阅读记录随章节与滚动位置保存，整书百分比按各章字数和章内滚动比例估算。
- 底栏最右侧进入原有 Reader 服务。该页面和本地书库分开。服务里的书和进度不会自动复制到本地，也不会经本应用自动同步到另一台设备。
- 书籍和进度保存在应用的 IndexedDB。清除应用数据或卸载可能导致丢失，请另外保留原书。

## 范围

TXT 支持 UTF-8、UTF-16 和 GB18030，最大 32 MiB。EPUB 最大 96 MiB，解析文字、简介、目录和常见位图封面。超长章节会分段。加密书、纯图片书、EPUB 正文插图与 PDF 尚未接入此版离线阅读器。书籍脚本及外链资源不会加载到书架。测试书未随应用分发。

## 构建

在仓库根目录运行 `python3 MobileReader/prepare.py`，将网页、思源宋体及授权文件复制到两个工程。脚本只在缺少本地配置时从 `build-profile.example.json5` 创建鸿蒙工程的 `build-profile.json5`，已有配置会保留。Android 需要 SDK 35、含 jlink 的完整 JDK 17 或 21，鸿蒙需要装有 HarmonyOS SDK 的 DevEco Studio。可单独构建任一平台，最后的验证脚本需要两端构建产物。

```sh
(cd Android/YuanYueAndroid && ./gradlew :app:assembleDebug :app:lintDebug)
(cd HarmonyOS/YuanYueHarmony && ./build-phone.sh)
python3 MobileReader/verify.py
```

验证脚本逐字节核对两包资源，拒绝额外的网页资源，并确认测试 EPUB 和签名材料没有混入安装包。独立 DevEco 工程压缩包已含资源，在解压后的工程目录直接运行 `./build-phone.sh` 即可。华为真机调试需有效的签名和包含目标手机的调试授权，详见 [鸿蒙工程说明](../HarmonyOS/YuanYueHarmony/README.md)。

## 复测

测试需要 Python 3、Node.js、系统 Chrome 和支持 GB18030 的 `iconv`。下列命令在仓库根目录执行。脚本在本地生成几何图案封面与原创测试正文。测试书使用真实书名验证排版，不含原书正文。请使用全新的本地测试会话。

```sh
npm install --prefix MobileReader --no-save --package-lock=false playwright@1.62.1 @playwright/cli@0.1.26
python3 MobileReader/prepare.py
python3 MobileReader/tests/generate_books.py
node MobileReader/tests/parser.cjs
python3 -m http.server 48328 --bind 127.0.0.1 --directory Android/YuanYueAndroid/app/src/main/assets/reader
```

在仓库根目录另开终端运行以下命令。

```sh
export PATH="$PWD/MobileReader/node_modules/.bin:$PATH"
playwright-cli -s=phone-test open http://127.0.0.1:48328/index.html --browser=chrome
playwright-cli -s=phone-test run-code --filename=MobileReader/tests/phone.js
playwright-cli -s=phone-test run-code --filename=MobileReader/tests/touch.js
playwright-cli -s=phone-test close
```

屏幕截图保存在 `output/playwright/`。这些测试覆盖共用页面，系统选书器、应用升级、返回键与存储生命周期仍需分别在实体手机上验证。需要本地打包时，先完成两端构建和上述两组截图测试，再运行 `python3 MobileReader/package_phone.py`。打包脚本使用未签名的工程模板。

## 资源许可

- Source Han Serif CN Medium 使用 SIL Open Font License 1.1，随包附带 `SourceHanSerif-OFL.txt`。
- fflate 0.8.3 使用 MIT 许可，随包附带 `vendor/fflate.LICENSE`。
- 书架布局和书脊取色沿用项目的 Swift 实现，状态切换参考本机 Animate UI Tabs 的滑动选中效果，使用原生 CSS 实现。
