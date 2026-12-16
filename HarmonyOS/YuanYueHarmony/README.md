# 元阅 HarmonyOS 手机版 1.1.0

包名为 `com.cyberzen.yuanyue`，版本号 1010000，支持 phone，兼容 API 12 起。默认打开本地书架。导入时通过系统文档选择器多选 TXT、EPUB。书架和阅读记录由 ArkWeb 本地存储管理，清除应用数据或卸载前请备份原书。

首次打开“阅读服务器”时，请填写自己的服务器地址并点击“连接”。未填写时不会访问服务器，关闭面板或按系统返回键即可回到书架。建议填写完整的 HTTPS 地址。省略协议时使用 HTTP，仅建议在可信局域网内使用。地址只在本次运行中保留。服务器页面支持刷新、修改地址和返回书架，无法调用本地选书器。修改时点击“清空输入”仅清除草稿，关闭面板会保留当前连接。

## 构建

在工程目录执行以下命令。完整项目中的共享资源位于 `../../MobileReader/web/`，已包含书架资源的独立工程只需执行最后一行。

```bash
python3 ../../MobileReader/prepare.py
./build-phone.sh
```

脚本使用 macOS 上 DevEco Studio 自带的 Node、JBR、SDK、Hvigor 和系统 Python 3。若安装位置不同，请将 `DEVECO_HOME` 指向 DevEco Studio 的 Contents 目录。脚本检查 HTML、CSS 引用，并逐个比对本地文件与未签名 HAP 的内容。产物为 `entry/build/default/outputs/default/entry-default-unsigned.hap`。

## 华为手机调试

用 DevEco Studio 打开本目录，连接开启开发者模式和 USB 调试的目标手机，确认手机上的调试授权。进入 File → Project Structure → Project → Signing Configs，选择 default，登录有此包名权限的华为开发者账号，使用 Automatically generate signature 为目标手机生成有效调试签名。应用设置后执行 Build Hap(s)，检查输出目录内的 `entry-default-signed.hap` 和构建日志。不要将签名材料或含凭据的工程配置分享给他人。

未签名包不能直接安装到普通华为手机。历史 OpenHarmony 测试签名不适用于此用途。若已有旧版本，请确认签名可兼容覆盖，避免直接卸载而丢失本地数据。

## 验收

1. 断网启动，核对状态栏、导航区、字体和本地书架布局。
2. 点击导入后取消，再次打开选择器，多选一本 TXT 和一本 EPUB，核对封面与章节。
3. 打开书籍，翻页后用系统返回键退回书架。关闭应用并重新打开，核对藏书和阅读进度。
4. 首次进入阅读服务器，核对空白或纯空格时无法连接。分别点击关闭、点击遮罩或按系统返回键，确认回到书架。
5. 断网填写地址并连接，检查失败重试和改地址。联网后使用可信服务器验证连接、刷新、清空草稿后取消、页面后退和返回书架。
