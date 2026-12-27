# 鸿蒙通知与账号设置

「设置 → 本机推送」默认关闭。只有登录后的用户主动开启时，客户端才检查服务端配置、按需申请通知权限并登记这台设备。登录、换号、令牌变更和退出互相隔离。关闭后，服务器按当前用户、鸿蒙渠道和设备登记编号删除记录。通知可能显示笔记摘要，开启前请留意锁屏通知预览的设置。

## 开通推送

1. 在 AppGallery Connect 创建与安装包包名一致的 HarmonyOS 应用，开通推送服务，用该应用对应的签名与 Profile 安装。`entry/src/main/module.json5` 的 `client_id` 必须写成该应用的 OAuth Client ID 字面量，不能用资源引用。正式包 `plus.aimo.notes` 使用 `6917625474028941954`。手机上的独立测试包 `plus.aimo.notes.test` 属于项目 `101653523866343207`，Client ID 为 `6917625518008246072`，打测试包时替换这两处，不要写进正式包。正式项目 `101653523865208683` 的服务账号先发送；华为返回 `80300007` 时再试 `HARMONY_PUSH_EXTRA_ACCOUNT_FILES` 里的账号。测试项目账号单独挂载，不要放进仓库或镜像。仅到期复习任务使用 `WORK`，以固定文案提醒用户，点击后进入对应笔记。其他内容和规则测试使用 `MARKETING`，按普通通知频控。消息自分类权益需在鸿蒙应用下单独申请。[接入准备](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-guides/push-config-setting/) · [分类与权益](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/push-apply-right/)
2. 为同一项目创建可调用 Push Kit 的服务账号。将其 JSON 密钥文件以只读方式挂载到服务器，确保仅后端运行用户能够读取。保留华为文件中的 `key_id`、`sub_account` 与 `private_key`。文件不要放入 Git、镜像、HAP 或日志。更换密钥后重启服务可立即丢弃旧的内存缓存。[服务账号授权](https://developer.huawei.com/consumer/en/doc/doccenter-capabilities/push-jwt-token/)
3. 在服务端运行环境提供下表两项变量。容器部署可以在私有 Compose 覆盖文件里为 `app` 添加 `environment` 与只读 `volumes`。仓库默认 Compose 不会自动挂载密钥，保留原有的 Android 配置即可。

| 环境变量 | 用途 |
| --- | --- |
| `HARMONY_PUSH_PROJECT_ID` | 正式包所在项目的数字项目 ID。请区分项目 ID 和应用的 OAuth 客户端 ID |
| `HARMONY_PUSH_SERVICE_ACCOUNT_FILE` | 正式项目服务账号 JSON 的绝对路径，在容器内可设为 `/run/secrets/aimo-harmony-push.json` |
| `HARMONY_PUSH_EXTRA_ACCOUNT_FILES` | 可选。其他项目服务账号 JSON 的绝对路径，逗号分隔。文件里的 `project_id` 决定发送地址。商店项目返回 `80300007` 时才继续尝试 |

启用需要部署本次修改过的服务器。未配置时，安卓 `huawei` 渠道继续走现有 V1，鸿蒙不会登记。服务器预检会在本地尝试签发 JWT，密钥不可用时返回关闭状态。预检通过只表示本地签名成功，项目权限、签名归属和通知送达仍需真机联调。

## 接口和行为

- 登录后调用 `GET /api/v1/push-devices/harmonyos` 可查询服务器是否可用。开启时调用 `POST /api/v1/push-devices`，参数为 `provider`、`token` 和可选的 `previousId`。鸿蒙使用 `harmonyos`。返回的登记编号按账号存在本机，令牌由系统管理。原有 `push_devices` 表可容纳两个渠道，无需额外迁移。
- 关闭和退出调用 `DELETE /api/v1/push-devices/harmonyos/:id`。登录已过期时，客户端清除本地登记并尝试撤销系统令牌。离线退出无法确认服务端停发，必要时先在系统设置里关闭本应用通知。服务器收到无效令牌反馈时清理对应行。
- 后端使用 Push Kit V3，通知通过 `clickAction.data` 将 `aimoTarget` 和可选的 `aimoMemoId` 交给 EntryAbility。热启动与冷启动共用校验。笔记仍由服务器按当前账号鉴权读取。[V3 通知与页面跳转](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/push-send-alert/)
- 设置页的头像来自系统图库，可先编辑再预览。客户端按正方形居中裁剪，重新编码为 JPEG 后通过 `avatar` 字段上传。昵称手动保存，邮箱只读。浅色、深色和跟随系统的选择保存在本机。「关于 Aimo → 检查更新」使用 AppGallery 的更新服务，结果取决于该包名的上架与分发状态。

## 验证

在 Aimo 仓库根目录执行以下命令。服务端用临时内存测试密钥和模拟 HTTP、数据库及文件读取。客户端测试替换系统通知、推送和首选项接口，运行实际会话逻辑。

```sh
pnpm --filter @aimo/dto build
pnpm --filter @aimo/server typecheck
pnpm --filter @aimo/server test --runInBand --runTestsByPath src/__tests__/harmony-push.test.ts src/__tests__/huawei-push.test.ts
node --test apps/harmony/tests/account.test.mjs
```

2026-12-26 本地通过 DTO 构建、服务端类型检查、双渠道发送与解绑、JWT 校验、无凭据默认关闭、主题恢复、通知跳转、令牌轮换、权限收回、退出失败和会话过期测试。自动化测试使用模拟传输。

同日用已部署的服务端向一台 MatePad 发送一条 V3 测试消息。API 22 临时诊断版在该设备取得 Push Kit 令牌。服务端只在一次独立调用中指定该设备，设置 `pushOptions.testMessage = true` 和 `aimoTarget = home`，未触发账号下的其他渠道。华为返回 `80000000`，平板的「更多通知」显示了预期标题和正文，点击后 EntryAbility 收到首页参数，未登录时显示登录页。

此次验证没有使用个人账号。登录后在「设置 → 本机推送」登记设备、定时复习下发和点击进入具体笔记，仍需独立验证。正式包没有临时诊断入口。

真机联调请使用专用测试账号。分别在安卓和鸿蒙登录，检查同一条复习提醒能各送达一次。在应用关闭、已打开、编辑笔记时点通知，核对跳转与草稿。再验证拒绝权限、撤销权限、换号、退出后停发和安卓独立续收。另需确认头像方向与裁剪、资料刷新、系统深浅色切换和应用市场升级弹框。
