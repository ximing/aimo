# AIMO for macOS (Native)

面向 macOS 14+ / 15+ 的纯原生 AIMO 客户端，采用 **SwiftUI + AppKit**（纯 SwiftPM 工程，无第三方运行时依赖，无 WebView）。Windows 与 Linux 继续沿用同仓 `apps/client`（Tauri 2）；GitHub Release 同时提供原有三端 Tauri 安装包与独立打包的原生 macOS 安装包 `AIMO-Native-<version>-macos-<arch>.dmg`（`AIMO Native.app`）。

## 核心特性（Phase 1 + macOS 系统集成）

- **认证与安全**：支持统一账号 OIDC 登录（`ASWebAuthenticationSession` + `aimomac://` PKCE 兑换 JWT）与邮箱密码登录，会话存于系统 Keychain，本地目录按服务地址与 `uid` 严格隔离。
- **首页三栏与高效筛选**：分类管理（新建 / 右键重命名 / 删除）、无限标签搜索展开、自定义日期区间与预设筛选、12 周热力图、关键词与向量语义检索、触底自动分页、每日回顾与推荐、跨端增量轮询、引用/反向链接/语义相关。
- **互动卡片与行内媒体**：待办清单 `- [ ]` 直接点击勾选（乐观更新 + 409 乐观锁）；音频附件行内播放胶囊（进度拖动 + 语音转写展开）；图片缩略图后台 `ImageIO` 降采样 + 32 MB 内存缓存 + 并发下载去重。
- **原生编辑器、拖放与识字**：AppKit `NSTextView` 封装（中文 IME 安全、`⌘↵` 提交、Finder/浏览器 `⌘V` 粘贴图片或文件、主窗口任意位置拖入图片/文件快速建笔记或追加附件）；草稿自动落盘恢复；**本机 Vision 离线识字（免费）**（支持图片附件与预览页一键提取文字）与云端 OCR；AI 标签、编辑内顺手新建分类、来源 URL、纯附件笔记。
- **原生语音录音 + 云端 ASR**：内置 `AVAudioRecorder` 麦克风录音（AAC `.m4a` + 实时电平条），支持直接附加音频（离线可用）或一键上传并调用 `/api/v1/asr/transcribe-and-wait` 将语音转文字填入正文。
- **离线写保护与回收站**：待同步笔记直接展示在主列表顶部并支持**原地编辑**、原子写盘、`clientRequestId` 幂等、编辑携带 `expectedUpdatedAt` 防 409 冲突（支持另存为私密新笔记）、超时不确定不自动重发；删除支持 5 秒 Toast「撤销」与轻量**回收站**（搜索 / 一键恢复 / 彻底删除）。
- **组合写作与导出**：多选卡片排序、稳定引用编号与重映射、按需触发 AI 生成初稿、单条与多选导出 Markdown（带 YAML frontmatter）、保存私密关联笔记。
- **间隔重复复习**：今日到期卡片翻面学习、键盘快捷键 `1/2/3/4/S` 评分、`expectedNextReviewAt` 防多端重复推进。
- **系统深度集成与低占用常驻**：
  - 全局快捷键 `⌃⌥⌘N`（任意应用随时唤出速记）、顶部菜单栏状态图标（显示待同步/待复习数）；
  - 系统级右键服务 **「发送到 AIMO」**（Safari / 终端 / Finder 等任意应用选中文字、图片或文件一键发送）；
  - AppKit `NSPanel` 桌面常驻小组件（跨桌面空间、拔屏自动回退），关闭空闲主窗口后主动释放主窗视图树、缩略图内存缓存与二级列表；
  - 设置页内置用户主动触发的 GitHub Releases **「检查更新」**。

## 构建、测试与安装

```sh
cd apps/macos
swift test
AIMO_PREVIEWS="$PWD/.build/review" swift test --filter WindowTests
./build.sh
./install.sh
```

- `build.sh` 自动同步 `apps/client/src-tauri/tauri.conf.json` 的版本号，默认使用本机首个 `Apple Development` 证书签名（也可通过 `AIMO_SIGN_IDENTITY` 指定），无证书时回退临时签名（ad-hoc）；并在仅 Command Line Tools 环境自动回退 `swiftc` 全模块直编。
- `install.sh` 仅安装至 `~/Applications/AIMO.app`（Bundle ID：`plus.aimo.notes.mac`），与既有 `/Applications/AIMO.app`（Tauri 版）并行共存，旧版自动备份至 `~/Library/Application Support/plus.aimo.notes.mac/Backups/`。

## 快捷键与系统集成

- `⌃⌥⌘N`：全局桌面快速记录（任意应用可用）
- `⌘N`：新建笔记
- `⌘↵`：保存编辑 / 桌面速记提交
- `⌘F`：聚焦搜索框
- `⌘E`：编辑当前选中笔记
- `↑ / ↓`：上下切换笔记列表并自动滚动跟随
- `⌘0`：打开主窗口
- `⌥⌘W`：显示或隐藏桌面小组件
- `⌘1 / ⌘2 / ⌘3 / ⌘4`：切换全部笔记 / 间隔复习 / 待同步队列 / 回收站
- `⌘R`：刷新
- `⌘,`：打开设置
- **拖入主窗口**：拖入 Finder 文件、截图或浏览器图片直接新建笔记或追加附件
- **系统右键服务**：任意应用选中文字/文件 → 右键 `服务 → 发送到 AIMO`
