# AIMO 桌面客户端

桌面端使用 Tauri 2 打开 AIMO 网站。macOS 12 及以上提供 AppKit 桌面卡片，首次启动时默认关闭。

## 在 Mac 上使用

1. 登录 AIMO，在「窗口」菜单中选「显示或隐藏桌面小组件」（⌥⌘W）。拖动卡片顶部空白处可以调整位置。
2. 「每日回顾」合并今日推荐与历史上的今天，按笔记 ID 去重，最多显示 12 条文字摘要。用左右箭头切换，点摘要在主窗口查看原文。跨日或唤醒时检查日期，右上角「…」可以手动刷新。
3. 点「快速记录」输入私有文字，按 ⌘Return 保存，按 Esc 返回回顾并保留草稿。在 AIMO 的菜单处于活动状态时也可以用 ⌥⌘N 速记。若保存结果不明确，先在首页核对，避免重复提交。
4. 开启卡片后，关闭主窗口可以继续使用卡片。点 Dock 图标、选择「打开 Aimo」或按 ⌘0 可重开主窗口。⌘Q 完全退出。下次启动时会恢复卡片和位置，按需创建主窗口。
5. macOS 13 及以上可以在卡片「…」菜单中开启「登录时启动」。推荐先把应用放进“应用程序”目录。系统若要求批准，请在登录项设置中确认。

## 数据与资源

卡片为桌面层的原生 NSPanel。速记使用按需创建的 NSTextView。主窗口关闭时，只有能判定为无未完成输入的首页才会释放。编辑中、有附件、上传任务、弹窗或状态不明确时，主窗口会隐藏并保留。

卡片通过主应用的 WKHTTPCookieStore 获取当前站点的 HttpOnly 会话，仅用临时 URLSession 请求同源接口，拒绝重定向。站点按桌面配置选择，支持 HTTPS 及本机回环 HTTP。退出或切换账号时清空当前显示。

回顾摘要和未提交的纯文本草稿按站点及账号分目录保存于 `~/Library/Application Support/com.aimo.app/DesktopCard/`，不会向卡片目录写入会话令牌。退出账号后保留本地文件，便于下次登录继续草稿。若需彻底清除，先确认草稿已保存，再退出应用并移除该目录。

## 开发与验证

在仓库根目录执行 `pnpm dev:client`。原生代码在 `src-tauri/macos`，窗口生命周期和原生调用位于 `src-tauri/src`。原生面板不加载网页，也不向远端页面开放 Tauri 权限。

- `pnpm --filter @aimo/client test` 会运行桌面契约测试。在有桌面会话和 Xcode 命令行工具的 Mac 上，额外使用隔离的 WebKit 会话、本机模拟服务及临时目录测试卡片。
- 在 `apps/client/src-tauri` 下运行 `cargo test --locked --lib` 检查链接、导航和笔记 ID 校验。
- 在 Mac 上安装两个 Rust 目标后，运行 `pnpm --filter @aimo/client exec tauri build --target universal-apple-darwin --bundles app` 打包通用应用。

网站应同时更新 `apps/web`。首页识别 `/home?memo=<id>&view=card`，按 ID 打开私有详情，响应 `aimo:quick-saved` 刷新第一页，并提供编辑器忙碌标记。旧站点可以使用已有回顾和私有速记接口，打开列表外原文及即时刷新依赖新版首页。
