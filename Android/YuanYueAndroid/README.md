# 元阅 Android 0.2.0

启动进入本地书架，使用系统文件选择器多选 TXT、EPUB。书籍和进度由本地网页保存，清除应用数据或卸载可能丢失，请保留原书。需要支持 IndexedDB 和现代 JavaScript 的 Android System WebView。

## 连接阅读服务器

首次从书架进入阅读服务器页面时，填写自己的服务器地址并点“打开”。应用没有内置服务器地址，未配置时不会自动连接。留空会提示填写，首次配置时点“取消”可返回书架。升级后沿用旧版保存的有效地址。可在工具栏更改地址、刷新或返回书架。

建议填写完整的 HTTPS 地址。省略协议时会使用 HTTP，请仅在可信局域网使用。服务器页面限制为所设地址的同源导航及资源，第三方图床、跨域登录等可能受限。

## 网络和兼容性

离线书架和服务器页都需要 WebView 的 JavaScript 能力。请只连接可信服务器，优先使用 HTTPS。为兼容局域网旧版阅读服务，工程允许 HTTP 明文流量。Android 6.0 不使用 Android 7.0 新增的网络安全配置和窗口调整属性。Android Lint 还会提示目标 SDK 版本、启动图标形状等兼容性问题。

## 构建

使用完整仓库，在 `Android/YuanYueAndroid` 目录执行以下命令。需要 Python 3、完整的 JDK 17 或 21、Android SDK Platform 35 及配套 Build Tools。用 `JAVA_HOME` 指向 JDK，用 `ANDROID_HOME` 指向 SDK，或在本目录的 `local.properties` 中设置 `sdk.dir`。首次构建通常需要联网下载依赖。修改共用网页或字体后请重新运行资源同步脚本。

### macOS 和 Linux

项目脚本使用 `curl` 和 `unzip` 下载并解压 Gradle 8.9。

```sh
python3 ../../MobileReader/prepare.py
./gradlew :app:assembleDebug :app:lintDebug
```

### Windows PowerShell

安装 Python 3 及 Python 启动器，安装 Gradle 8.9 并将其 `bin` 目录加入 `PATH`。首次克隆后请直接使用系统的 `gradle` 命令。项目中的 `gradlew.bat` 依赖已解压的项目本地缓存。

```powershell
py -3 ..\..\MobileReader\prepare.py
gradle :app:assembleDebug :app:lintDebug
```

安装包路径为 `app/build/outputs/apk/debug/app-debug.apk`。应用 ID 为 `com.cyberzen.yuanyue`，版本号为 2。覆盖升级需使用同一调试证书。
