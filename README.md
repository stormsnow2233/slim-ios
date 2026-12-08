# 拾卷 iOS

这是拾卷的独立 iOS 仓库，包含 Xcode 工程、回归测试和未签名 IPA 构建流程。Android 版位于 [stormsnow2233/slim](https://github.com/stormsnow2233/slim)。

## 当前状态

当前已实现的 iOS 16+ 功能（与 Android `v4.06` 对齐）：

- 通过侧边栏切换书架、小说、漫画和设置；书架分区展示藏书与最近阅读；离线时自动显示顶部提示条并在进入小说/漫画阅读页后隐藏，同时持久保留书架作品与磁盘封面
- 经典 / MiuiX 风格主题切换 + **Kindle 电子书模式**（OLED 纯黑 / LCD 黑白底可选、关闭全局动画、自动调暗与恢复亮度）
- 本地书架与 UserDefaults 持久化，`CoverDiskCache` 磁盘持久化小说/漫画封面与插图
- TXT、PDF、EPUB 导入；TXT 导出
- 书籍详情支持**分卷标题展示**、绿色「已缓存」标签，以及「全卷下载 / 分卷下载（增删管理）/ 更新下载」三模式缓存
- 轻小说文库直连网页分卷目录与插图抓取，下架已失效的 `17K` 源
- 阅读器四模式切换：**上下滚动 / 左右翻页 / 日漫翻书（RTL）/ 仿真翻书（`UIPageViewController` 真实卷页）**，切换模式自动按字符/滚动比例保留进度
- 小说图文混排：仿真翻书与分页模式均正常展示插图，支持点击大图双指缩放预览；进度条滑块支持逐页触感震动反馈；内置 `AVSpeechSynthesizer` 离线中文听书与倍速控制
- 漫画模块支持全话/分话/更新离线缓存与离线直读、兼容新版漫画柜 `SMH.reader({"images":...})` 解包与包子漫画封面过滤，阅读器支持四模式切换、页码滑块触感震动、双击/双指缩放与整话缩略图预览
- 实验性功能页提供**开发者模式**与搜索全源耗时/状态实时诊断 + **调试日志（DevLog）**一键复制

## 最近完善

- 移植 Android `v4.00`–`v4.06` 核心体验：仿真卷页翻书（小说插图 + 漫画）、日漫翻书、 Kindle 电子书模式、三模式增量缓存与漫画离线缓存、进度条逐页触感震动、阅读隐藏离线横幅、轻小说文库直连分卷目录及封面防丢失持久化

## 开发环境与 GitHub Actions 构建

项目支持 iOS 16 及以上。推送到 `main`、向 `main` 提交 Pull Request 或手动触发时，[iOS Build](https://github.com/stormsnow2233/slim-ios/actions/workflows/ios-build.yml) 会在 macOS runner 上运行回归测试，并使用 Xcode 构建未签名 IPA。

在 GitHub 仓库的 **Actions → iOS Build → Run workflow** 可手动构建。完成后进入对应运行页面的 **Artifacts**，下载 `Shijuan-iOS-unsigned-IPA`。从旧仓库的版本升级时，使用原来的签名工具覆盖安装；新仓库的构建号从旧仓库的 Build #29 继续递增。

## 构建

工程已包含 `Shijuan.xcodeproj`，无需重新创建项目。在 macOS 上也可执行：

```bash
xcodebuild -project Shijuan.xcodeproj -scheme Shijuan \
  -sdk iphoneos -configuration Release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

输出为未签名 `.app`；将其放入 `Payload/` 并压缩为 `.ipa` 后，再使用自己的开发者证书签名。iOS 构建需要 macOS/Xcode；Windows 上建议通过上述 GitHub Actions 工作流构建。
