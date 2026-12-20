![拾阅 · 拾起一本书，接着上次读](docs/banner.svg)

<div align="center">

**[下载最新版 IPA](https://github.com/yr123466/Shiyue-Release/releases/latest)**　 ·　[历史版本](https://github.com/yr123466/Shiyue-Release/releases)　 ·　[问题反馈](https://github.com/yr123466/Shiyue-Release/issues)

</div>

# 拾阅

**个人免费 · 源码公开 · 仅限非商业使用**　[使用许可](LICENSE) · [云端构建](https://github.com/yr123466/Shiyue-Release/actions/workflows/ios.yml) · [使用指南](GUIDE.md)

允许个人学习、修改、自行打包、签名和按许可免费分享。未经另行书面授权，禁止倒卖 IPA、换皮售卖、收费代打包及变相收费。分享时请保留署名、项目地址及许可全文，改版请注明非官方身份及主要改动。请优先使用上方的官方下载入口。


给 iPhone 和 iPad 的本地阅读器。把散落在文件和网盘里的书收进书架，离线阅读，随时回到上次读到的位置。

| 功能 | 使用方式 |
| --- | --- |
| 书架 | 支持 TXT、EPUB、Markdown、DOCX 与文字版 PDF。自动提取 EPUB 封面和 PDF 首页，长按书籍可从相册选择或主动联网搜封面。 |
| 导入 | 从「文件」、百度网盘、阿里云盘、夸克网盘、WebDAV 或 OpenList 选书。单本上限 64 MB。 |
| 后台下载 | 粘贴 HTTPS 原文件直链，或在阿里直连和 OpenList 原生目录长按书籍。下载中心可暂停、继续和重试。网页下载建议保留前台。 |
| 阅读 | iPad 横屏自动双页，可切换单页或滚动。自定义多字体回退、字重、缩进、纸色、边距与手势。 |
| 精读 | 长按选中正文，可做五色高亮、划线、摘抄、写笔记、查询词典、系统翻译和分享图片。宽屏支持摘抄侧栏。 |
| 摘抄 | 按书籍、章节、颜色和日期筛选，点击回原文，导出 Markdown。 |
| 朗读与统计 | 从当前阅读位置或所选句开始朗读，支持语音、语速与定时。点「今日阅读」查看每日目标、阅读日历与每本书的用时。 |
| 多设备 | 在两台设备导入相同原件并连接同一 WebDAV 目录，同步阅读进度与书签。摘抄和笔记同步默认关闭。 |

## 备份与恢复

在「我的 → 备份与恢复」开启每日自动备份后，每天首次打开应用时会保存完整书库，保留最近三份。也可以手动导出，或选择已有备份合并恢复。卸载前请务必将备份保存到其他位置。

## 安装与更新

1. 使用 iOS / iPadOS 17 或更高版本。在[最新发布](https://github.com/yr123466/Shiyue-Release/releases/latest)下的 Assets 下载以 `.ipa` 结尾的安装包，另附 SHA-256 校验文件。
2. 安装包未签名，需自行签名。覆盖更新时保持签名身份和 App ID 一致。升级前请先将备份导出到拾阅目录以外。
3. 在「我的 → 软件更新」查看最新构建。日常修复只增加构建号。

## 自己构建

- **GitHub Actions**　将本仓库 Fork 到公开仓库，进入 Actions，启用工作流后选择 **Shiyue IPA → Run workflow**。成功后在该次运行的 Artifacts 下载压缩包，内含未签名 IPA 与 SHA-256 文件。仅需标准运行器，无需上传 Apple 证书或个人令牌。
- **本地 Xcode**　先在仓库根目录运行 `swift ci/Icon.swift` 生成应用图标，再打开 [Shiyue.xcodeproj](Shiyue.xcodeproj)，选择 Shiyue 方案即可在模拟器运行。真机需要选择开发团队及可用的 Bundle ID。
- **命令行**　在安装 Xcode 的 macOS 依次运行 `python3 QA/Fixtures.py`、`swift test` 和 `bash ci/build.sh unsigned`。产物保存在 `dist/`。更多构建说明见[使用指南](GUIDE.md#构建与验收)。

## 数据与隐私

书籍默认保存在本机。WebDAV 同步传输书籍指纹、阅读位置与书签。开启独立摘抄同步后，所选正文、笔记和书籍信息会以明文发送到指定 WebDAV。完整备份包含原件与笔记且未加密，请妥善存放。主动搜索封面时会将关键词发送给 Open Library。网盘登录和更新检查会连接相应服务。

反馈问题时请注明系统版本、构建号和复现步骤。公开反馈中请隐藏账号、授权信息和私人文件。
