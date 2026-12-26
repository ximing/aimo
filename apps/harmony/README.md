# Aimo · 鸿蒙原生客户端

用 DevEco Studio 打开 `apps/harmony`。项目使用 ArkTS、ArkUI 和 Stage 模型，面向 HarmonyOS 7.0 及以上手机，含大屏折叠机和多窗口。已注册的包名为 `plus.aimo.notes`，版本 1.0.0。当前处于开发验证阶段。

[开发计划](PLAN.md) · [推送配置和验收](PUSH.md) · [安卓端基线 1.4.12](https://github.com/ximing/aimo-app/tree/4daeab7)

## 原生界面预览

下图由 DevEco Previewer 渲染，登录页直接从应用入口启动。其他界面在临时工程中使用本地示例数据，未将示例账号或笔记打进客户端。

| 窄屏笔记列表 | 展开后同时阅读与浏览 |
| --- | --- |
| [![单栏列表](docs/phone.jpg)](docs/phone.jpg) | [![双栏详情](docs/unfolded.jpg)](docs/unfolded.jpg) |

[![宽窗口的导航、列表与编辑器](docs/expanded-editor.jpg)](docs/expanded-editor.jpg)

[登录页](docs/login.jpg) · [深色模式编辑器](docs/dark-editor.jpg)

## 从哪里开始

登录后，点底部「写笔记」新建。图片、识字和语音都可从底栏直接进入。右上角可搜索、筛选或打开复习、回顾和账户设置。展开后，左侧列表用于选笔记，右侧用于阅读和编辑。编辑时锁定导航，点「取消」或系统返回会先检查未保存的修改。

| 范围 | 当前实现 |
| --- | --- |
| 账户 | 邮箱密码登录、按服务端策略注册、Asset Store Kit 保管会话、过期处理、退出、昵称和头像、外观和关于 |
| 笔记 | 分页和下拉刷新、创建、编辑、删除确认、修改分类、标签、公开状态、来源、复制和系统分享正文、引用与反向链接、相关笔记 |
| 查找和回顾 | 分类、多标签、日期和排序、语义搜索和按账号隔离的历史、每日推荐、往年今日、近 12 周活跃度、按日期查看复习卡片 |
| 附件 | 系统相册、拍摄、文件、录音、OCR、异步语音转写、图片缩放、音视频播放和文件保存。笔记保存需要非空正文，识别结果可以修改 |
| 系统服务 | 应用市场检查更新。通知默认关闭，后端将鸿蒙 Push Kit V3 和安卓 V1 分流，支持设备解绑及点通知打开笔记、复习或首页 |

客户端沿用移动端的 `https://m.aimo.plus/api/v1`。更改自托管地址时，检查 [Protocol.ets](entry/src/main/ets/core/Protocol.ets) 中的 `HOST`。笔记保存在服务端。识字或转写会先上传所选附件，即使随后放弃编辑，服务端也可能已有该附件。编辑中的临时内容保存在内存，切换窗口尺寸会保留，杀进程后不保证恢复。

## 窗口与折叠

- 可用宽度小于 600 vp 时单栏显示。从列表打开详情后，返回可继续浏览。600 vp 起可并排展示列表和详情或编辑器，1080 vp 起加入常驻导航。
- 有可用折痕信息时，先扣除窗口偏移并将像素换算为 vp。左右两侧都够用时避开竖向折痕。横向折痕且上下空间足够时切换为上下排列。窗口不覆盖折痕、上报失败或分屏空间不足时，按可用尺寸布局。
- [EntryAbility](entry/src/main/ets/entryability/EntryAbility.ets) 监听窗口和折叠事件。[Layout](entry/src/main/ets/core/Layout.ets) 计算各栏尺寸。[Workspace](entry/src/main/ets/pages/Workspace.ets) 保持同一编辑器与列表实例，按尺寸调整可见性。通知在编辑结束后处理。系统键盘弹出时由 ArkUI 调整可用区。

## 构建与运行

正式工程的开发态版本、最低和目标 SDK 均设为 `26.0.0`，设备类型仅声明 `phone`。参照[华为版本配套关系](https://developer.huawei.com/consumer/cn/doc/harmonyos-releases/deveco-studio-new-features-2600/)和[应用升级兼容说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-releases/app-compatibility-upgrade/)。无第三方运行时依赖。

1. 用配套的 DevEco Studio 打开此目录，配置 HarmonyOS 7 手机或模拟器。需要真机安装时，在 **File → Project Structure → Signing Configs** 生成或选用与包名和设备匹配的调试签名，绑定 default 产品，再运行 entry。
2. 签名文件和密码只在本机保留。DevEco 可能改写受版本控制的 `build-profile.json5`，提交前检查文件差异。应用只声明联网和使用期间的麦克风权限，照片、文件和拍摄使用系统选择器。
3. 在 macOS 上也可从本目录构建。默认读取 `/Applications/DevEco-Studio.app/Contents`，可用 `DEVECO_HOME` 指定其他安装路径。未配置签名时只生成未签名 HAP。正常产物位于 `entry/build/default/outputs/default/`。

```sh
bash scripts/build.sh
```

配套工具链尚未安装、只有 DevEco Studio 6.0.2 时，使用以下独立的编译自检。脚本在临时目录构建 API 22 副本，排除签名设置，退出时清理临时工程。验证产物在 `build/check-sdk22/entry-default-unsigned.hap`，不可用于正式发版或直接装机。

```sh
bash scripts/build.sh --check-sdk22
```

## 验证记录

2026-12-26 在 macOS arm64 上完成以下检查。

| 检查 | 结果 |
| --- | --- |
| 完整工程 API 22 编译 | DevEco 6.0.2.130 成功，唯一提示为没有签名配置。检查 HAP 压缩包完整性、Ark 字节码、设备类型、旋转和权限声明，未包含本地签名文件 |
| 客户端逻辑 | 39 项通过。使用实际 ArkTS 逻辑与模拟的 Kit、文件、网络和存储接口，覆盖窗口断点、折痕、账号切换、附件、录音中断、识别重试、筛选和日期等 |
| 服务端 | DTO 构建、服务端类型检查及编译通过。两种推送渠道 14 项自动化测试通过。仓库 lint 通过，仍有告警 |
| 原生预览 | 核对登录、列表、搜索、筛选、设置、双栏详情、三栏编辑和深色界面。在同一编辑器中注入未保存的中文，依次调整容器宽度 360 → 800 → 1160 → 360 vp。编辑器仅创建一次，收起后输入与标签仍在 |
| MatePad 实测 | 临时副本使用 API 22、平板声明和调试签名。在 2800 × 1840 的 API 24 设备上验证启动、空登录校验、注册页和返回。使用临时诊断版验证单机通知与点击回跳，详见 [推送验证](PUSH.md#验证) |
| 正式工程 | 仍为最低 API 26.0.0，仅声明手机。API 26 构建、鸿蒙 7 手机及实体折叠屏验收仍待完成 |

在仓库根目录执行客户端与服务器回归。客户端测试用 Node.js 24 或 26 直接运行，CI 会单独运行该组测试。原生构建需要华为 SDK。

```sh
node --test apps/harmony/tests/*.test.mjs
pnpm --filter @aimo/dto build
pnpm --filter @aimo/server typecheck
pnpm --filter @aimo/server build
pnpm --filter @aimo/server test --runInBand --runTestsByPath src/__tests__/harmony-push.test.ts src/__tests__/huawei-push.test.ts
pnpm lint
```

### 仍需鸿蒙 7 实机验证

1. 用独立测试账号验证邮箱登录、杀进程恢复、过期和换号。新建带分类、标签、引用和图片的私有笔记，在 Web 端核对，随后编辑、查询和删除。检查返回搜索时关键词和列表位置。
2. 外屏输入中文并保持输入法打开，依次展开、旋转、分屏、收起，核对光标、未保存正文、选中项、附件和返回路径。半折时检查系统折痕、安全区和键盘遮挡。
3. 验证图库与拍摄、文件、拒绝录音权限、录音切后台、弱网上传重试、真实 OCR 和 ASR、音视频播放及分享。
4. 按 [PUSH.md](PUSH.md) 配置并部署后端后，验证真实通知送达、令牌轮换、退登停发与冷启动回跳。应用市场检查更新还需可用的分发记录。
