# Reset Radar

在 macOS 桌面查看 Codex 和 Antigravity 的剩余额度、未来 24h / 48h 的 Codex 额外重置概率，以及 Tibo 最新两条 X 原帖的中文摘要。点击额度圆环，在小组件旁查看各模型的重置时间。

<p align="center">
  <img src="docs/images/Light.png" alt="浅色桌面小组件，显示两组额度圆环、重置概率和两条示例摘要" width="43%">
  <img src="docs/images/Dark.png" alt="深色桌面小组件" width="43%">
</p>

以上及下方预览均由 SwiftUI 使用模拟数据渲染。真实预测和中文摘要来自 [codex-reset.com](https://codex-reset.com/)。本项目为独立开发的 Mac 客户端。

[安装](#安装) · [通知](#智能通知) · [开发与测试](docs/DEVELOPMENT.md) · [路线图](TODO.md) · [MIT 许可](LICENSE)

## 怎么读

| 区域 | 显示内容 | 点击后 |
| --- | --- | --- |
| 左侧双环 | Antigravity 的 Gemini 在外圈，Claude 在内圈。上方短弧表示 5 小时额度，下方长弧表示周额度 | 展开额度面板 |
| 中间圆环 | Codex 的剩余百分比。只有周额度时显示整环，有 5 小时额度时自动分段 | 展开额度面板 |
| 右侧概率 | 全员额外重置的预测。两个窗口都从网站计算时间起算，过期后整组淡化 | 打开预测来源 |
| Tibo | [@thsottiaux](https://x.com/thsottiaux) 的两条中文摘要，每条至多三行 | 打开对应 X 原帖 |
| 底部时间 | 「上次刷新」取最近一次成功获取数据的时间，「预测更新」取上游计算时间。按北京时间显示 | — |

分段圆环从两端对称收缩。额度越少，5 小时额度越集中在正上方，周额度越集中在正下方。只有周额度的整环仍从 12 点方向顺时针显示剩余量。

菜单栏仪表盘也能打开详情。右上角可切换倒计时和重置时间，点击外部或按 Esc 收起。桌面空间不足时面板会换边或覆盖原位置。

<p align="center"><img src="docs/images/Menu-Compare.png" alt="菜单栏详情的倒计时与重置时间两种模式" width="90%"></p>

## 安装

当前版本支持大号桌面小组件（`.systemLarge`）。部署目标为 macOS 14+，构建脚本面向 Apple Silicon，需要完整 Xcode。已在 macOS 27.0、Xcode 27.3 上验证。项目提供源码，由使用者在本机构建和签名。

### 1. 准备额度工具

用常用账号在本机登录需要的 CLI。菜单栏应用会直接运行下列路径，终端里的别名不会生效。

| 来源 | 应用查找的可执行文件 | 读取方式 |
| --- | --- | --- |
| Codex | `~/.local/bin/codex` | `app-server --stdio` 中的 `account/rateLimits/read` |
| Antigravity | `~/.local/bin/agy` | `usage --json` |

可用 `command -v codex` 和 `command -v agy` 确认实际位置。路径不同可在 [MeterCLI](Sources/App.swift) 中调整后再构建。缺少其中一个工具时，对应额度留空，其余来源仍可使用。

### 2. 本机构建

```bash
git clone https://github.com/Tibefox/ResetRadarWidget.git
cd ResetRadarWidget
./build.sh
```

首次构建请先运行脚本。它会生成本机通信密钥，编译应用和扩展，并验证签名。构建完成后首次安装可执行以下命令。若目标路径已有同名应用，命令会跳过安装。

```bash
mkdir -p "$HOME/Applications"
if [ ! -e "$HOME/Applications/Reset Radar.app" ]; then
    mv ".build/Xcode/Build/Products/Release/Reset Radar.app" "$HOME/Applications/"
    open -g "$HOME/Applications/Reset Radar.app"
fi
```

升级时先从菜单栏详情的「…」退出旧版，再将新构建的应用移到原安装位置并重新打开。请避免同时运行两份副本。

### 3. 添加到桌面

右键点击桌面空白处，选择「编辑小组件」，搜索 **Reset Radar** 或 **重置雷达**，添加大号组件。首次获取额度可能需要数秒。登录启动可在「系统设置 → 通用 → 登录项与扩展」里添加刚安装的应用。

## 智能通知

在菜单栏详情的 **… → 智能通知** 中允许发送通知，并按需开关三类提醒。系统授权由 macOS 管理。

- **额度恢复**　读取到额度从零回升，或跨过重置点后余额增加时提醒。同轮结果合并发送。
- **Codex 额外重置**　上游新增已确认的重置记录时提醒。个人到账情况以实际额度为准。
- **重置预警**　未来 24h 概率升至 70% 时附上两个窗口的预测。回落到 60% 或以下后才会重新触发，两次至少间隔 6 小时。

首次观察只建立基准。过期预测不会触发预警。

## 刷新与隐私

菜单栏应用每分钟尝试查询一次额度，公开接口共用请求间隔。WidgetKit 决定实际重绘时间，睡眠、断网、服务限流和系统调度都可能造成延迟。退出菜单栏应用会暂停新数据采集。

应用依赖 CLI 自身的登录状态，不读取密钥文件或对话历史，也不会把个人额度发给预测网站。菜单栏应用在沙盒外运行，小组件在沙盒内运行。两者通过本机回环地址交换加密快照。请勿分享 `.build`、本机构建的应用或含真实数据的调试文件。详见[数据流和限制](docs/DEVELOPMENT.md#数据与隐私)。

## 开发

```bash
./test.sh
./Tests/check-alerts.sh
./Tests/check-taps.sh
```

三组检查默认使用离线样本，不需要 CLI 账号。参见[开发指南](docs/DEVELOPMENT.md)和 [TODO](TODO.md)。

## 来源与许可

- Data: [codex-reset.com](https://codex-reset.com/) · [接口说明](https://codex-reset.com/developers) · [Reset Radar](https://www.codexreset-news.com/)
- 模型图标取自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，保留[原始 MIT 许可](Sources/LobeIcons-LICENSE.txt)。
- 本项目代码采用 [MIT 许可](LICENSE)。品牌标识、第三方数据与帖子内容归各自权利人所有。
