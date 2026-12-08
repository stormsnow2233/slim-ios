# 拾卷 iOS (v5.00 · React Native + Swift 原生引擎 + 自托管热更新)

这是拾卷的独立 iOS 仓库。`v5.00` 将界面层重构为 **React Native (`0.81.6`, Hermes)**，底层网络抓取、书源/规则引擎、缓存存储、`TextKit` 分页、语音听书与 `UIPageViewController` 真实卷页动画保留在 **Swift 原生引擎**，并接入 **100% GitHub 自托管 OTA 应用内热更新**。

每次界面调整、布局改动、规则更新、番茄字体映射或文库索引调整，只需在**应用内「设置 → 应用内热更新（免重签）」一键下载并切换**，**无需每次重新打包和重签 IPA**（无新原生能力变更时永久免重签）。Android 版位于 [stormsnow2233/slim](https://github.com/stormsnow2233/slim)。

## 核心特性（v5.00）

- **应用内免重签热更新（Self-hosted Hermes OTA）**：
  - 推送至 `main` 后，[OTA Bundle](https://github.com/stormsnow2233/slim-ios/actions/workflows/ota-bundle.yml) 自动编译 Hermes 字节码 `main.jsbundle` 与资源文件并发布到仓库 `ota` 分支。
  - 原生壳 `OTABundleManager` 内置 `raw.githubusercontent.com` + 国内镜像兜底（支持在设置内自定义镜像根地址）、**SHA-256 严格校验**、Hermes 魔数检验、实时下载重载，以及**连续两次启动异常自动回退内置初始包**保护机制。
  - 所有现有书架 (`shijuan.ios.books.v2`)、小说/漫画离线缓存与阅读偏好无缝保留升级。
- **双源小说 & 漫画阅读体验**：
  - 侧边栏切换 **书架 / 小说 / 漫画 / 设置**（关于页面连续点击 10 次可开关隐藏 **JM 漫画**入口）。
  - 离线横幅在阅读器内自动隐藏；支持 **上下滚动 / 左右平移 / 日漫右翻 (RTL) / 原生仿真卷页 (`UIPageViewController`)** 四种翻页模式，小说仿真模式同样支持插图渲染与全屏双指缩放预览，滑块拖动支持逐页触感震动反馈。
  - **Kindle / 墨水屏模式**：OLED 纯黑 / LCD 高对比切换、禁用界面动画、自动屏幕亮度调节与退出恢复。
  - 支持 TXT / PDF / EPUB 导入、TXT 导出、多源实时诊断搜索、`AVSpeechSynthesizer` 离线中文听书与倍速控制。

## 本地开发与校验

```bash
# 安装 JS 依赖
npm install

# TypeScript 类型检查
npm run typecheck

# 本地打包 Hermes OTA Bundle 与资源清单（输出到 dist-ota/）
npm run build:ota

# macOS 上安装原生 Pods 并构建 iOS 工程
cd ios
RCT_USE_RN_DEP=1 pod install
cd ..
xcodebuild -workspace ios/Shijuan.xcworkspace -scheme Shijuan \
  -sdk iphoneos -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## GitHub Actions 自动化构建与安装

- **[OTA Bundle](https://github.com/stormsnow2233/slim-ios/actions/workflows/ota-bundle.yml)**（`ubuntu-latest`）：在推送 `main` 时构建 Hermes `main.jsbundle` 与资源文件发布至 `ota` 分支，供应用内一键热更。
- **[iOS Build](https://github.com/stormsnow2233/slim-ios/actions/workflows/ios-build.yml)**（`macos-15`）：执行 `npm run typecheck`、Swift `novel-check` 回归测试、`pod install` 及 Xcode Release 构建，产出未签名 IPA 产物 `Shijuan-iOS-unsigned-IPA`。
- **安装方式**：从 Releases 或 Actions Artifacts 下载未签名 `.ipa`，使用 **TrollStore / AltStore / SideStore / Sideloadly** 等签名/安装工具签名安装或覆盖升级即可；之后纯 JS/UI/规则更新均可在应用内完成热更新，无需重复签名。
