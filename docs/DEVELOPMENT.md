# 开发指南

[返回首页](../README.md) · [路线图](../TODO.md)

## 代码入口

| 文件 | 职责 |
| --- | --- |
| [App.swift](../Sources/App.swift) | 菜单栏应用、CLI 子进程、公开接口调度、本地监听和 WidgetKit 重载请求 |
| [Quota.swift](../Sources/Quota.swift) | 额度解析、有效期、加密快照和本地读取 |
| [Radar.swift](../Sources/Radar.swift) | 北京时间、上游预测与中文原帖解析、退避和快照缓存 |
| [SmartAlerts.swift](../Sources/SmartAlerts.swift) | 恢复判定、预警阈值、去重、通知授权及发送 |
| [Widget.swift](../Sources/Widget.swift) · [Card.swift](../Sources/Card.swift) | 时间线、额度环、文章链接、状态与动效 |
| [QuotaPanel.swift](../Sources/QuotaPanel.swift) · [QuotaWindow.swift](../Sources/QuotaWindow.swift) · [PanelPlacement.swift](../Sources/PanelPlacement.swift) | 面板内容、展开与收起、点击外部关闭、窗口位置 |

## 数据与隐私

### 本机额度

菜单栏应用以普通非沙盒进程运行。每轮并行启动两个 CLI，要求可执行文件位于 `~/.local/bin`。仅将指定查询交给 CLI，不发起模型对话。CLI 通过自身的账号访问相应服务，可能产生网络请求。应用不会把 CLI 输出附在公开接口请求中。

- Codex 读取 `account/rateLimits/read`，优先使用 `rateLimitsByLimitId.codex`，再回退到 `rateLimits`。根据窗口分钟数 300 或 10080 区别 5 小时和一周。剩余百分比为 `100 - usedPercent`。
- Antigravity 解析 `agy usage --json` 中的模型组和额度桶。以 `remaining_fraction × 100` 计算剩余百分比，识别 `5h` 和 `weekly`。当前映射针对 Gemini 与 Claude/GPT 共享组，实际可用组由账号及 CLI 决定。
- 单次 CLI 查询约 42 秒超时。应用按约 60 秒启动下一轮，唤醒后不会密集补查。新读数失败时，应用最多复用 5 分钟内且未到重置时间的额度。小组件可见内容还受系统重绘时机影响。

### 进程间传输

`build.sh` 在 `.build/LocalBridge.bin` 生成随机的 32 字节本地密钥，同一工作副本后续构建复用该文件。两个目标各自嵌入一份。小组件仅连接 `127.0.0.1:49372`，应用返回由 CryptoKit ChaChaPoly 封装的最新快照，随后断开连接。客户端不能通过这个端口执行命令。

密钥随本地应用打包，能读取应用资源的进程也可能取得密钥。这不是隔离同一用户下其他进程的安全边界。请从源码构建，不要分发本机产物。仅运行一个宿主，并确保扩展与宿主来自同一次安装。

### 公开数据

正在使用的两个 [codex-reset.com](https://codex-reset.com/developers) 接口共用一个请求时钟。发出请求前写入下次可请求的时间，间隔至少 60.25 秒，同时遵守 `Cache-Control`、`Age` 和 `Retry-After`。预测失败会逐步延长间隔。正常情况下约每 5 至 8 分钟给中文原帖分配一次请求机会。小组件不独立访问上游。

| 接口 | 使用的字段 |
| --- | --- |
| [forecast](https://codex-reset.com/api/forecast) | `probabilities.rounded_24h`、`rounded_48h`、`updated_at`、`last_reset_at` 和响应头 `X-Published-Expires-At` |
| [feed](https://codex-reset.com/api/feed?locale=zh) | `profile.handle`、`locale`、`fetched_at`、可用的中文翻译、非回复原帖 ID 与时间 |

预测仅采用顶层滚动概率，排除基准模型、信号分及混合重置卡数据。断网时保留上次可信的公开快照，过期会淡化预测。原帖按 ID 去重，只保留最近两条，长文摘录优先保留与重置有关的完整句子。`RadarAPI` 中的旧版日预测解析供兼容和测试使用。

公开快照保存在应用和扩展各自的缓存目录。通知偏好及公开预测的去重状态保存在应用偏好里。个人额度的恢复检测只在内存里保留最近一次有效观察。首次运行时不会把历史变化当成新通知。

## 开发与验证

先执行 `./build.sh` 生成密钥，再打开 `ResetRadar.xcodeproj`。使用本机签名，构建脚本会执行 `codesign --verify --deep --strict`。开发期间不要同时运行构建目录和安装目录中的应用。

```bash
./test.sh
./Tests/check-alerts.sh
./Tests/check-taps.sh
./MenuPreview/render.sh
./demo.sh
```

- `test.sh` 检查解析、退避、跨日、过期、去重、加密快照和浅深色实际渲染。
- `check-alerts.sh` 检查提醒阈值、冷却和独立通知编号，不申请权限或发送通知。
- `check-taps.sh` 检查点击路由、冷启动回调、面板定位和关闭，使用当前图形登录会话。
- `MenuPreview/render.sh` 和 `demo.sh` 离线生成菜单栏预览、状态图和动效。输出在 `Previews/`，默认使用 [SampleData.swift](../Tests/SampleData.swift)，不会发布本机额度。更新文档图片时仅复制确认使用模拟数据生成的文件。
- 格式遵循 `.swift-format`。保留外部 JSON 的原始字段拼写，方便核对响应。

```bash
xcrun swift-format lint --strict Sources/*.swift Tests/*.swift MenuPreview/{CheckMenu,Render}.swift
pluginkit -m -A -D -v -i local.tfox.ResetRadar.widget
```

## 手动验收

1. 打开安装目录中的应用，确认菜单栏仪表盘出现。检查上一条命令列出的扩展路径是否对应这份应用。
2. 添加大号小组件。核对菜单栏与桌面额度，点击圆环、概率和原帖，分别确认面板和来源链接。测试点击面板外部及 Esc 关闭。
3. 切换时间模式并展开数据源，检查靠近屏幕边缘时仍能读到所有行。对照浅色、深色和减弱动态效果。
4. 需要验证横幅时，先授权通知，再从菜单栏退出应用。以下命令会真实发送四条标注 DEMO 的模拟通知，每条间隔约 10 秒。演示状态与真实判定分离。

```bash
open -g "$HOME/Applications/Reset Radar.app" --args --demo-alerts
```

仅在希望启用时使用 `--enable-login` 或 `--enable-alerts` 作为冷启动参数。前者仅为当前用户安装目录下的应用请求登录启动，后者调用 macOS 通知授权。普通启动不会重新注册登录项。

## 常见问题

- **菜单栏有数据，桌面暂未变化**　检查是否安装了多个副本，确认登录项指向安装路径。WidgetKit 会自行安排重绘，宿主每分钟查询并不意味着每分钟必定重绘。
- **只有某一组额度为空**　检查对应工具路径、可执行权限和 CLI 登录状态。没有返回的窗口不会被当成 0%。
- **预测变灰**　检查预测更新时间和上游发布期限。上次刷新时间也可能来自刚成功的额度查询。
- **贡献问题报告**　请附系统版本、Xcode 版本、复现步骤和脱敏后的字段结构。请勿贴出令牌、CLI 原始响应、含个人额度的截图或本地密钥。
