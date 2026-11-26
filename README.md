# 进度备忘录（jindu-memo）

一个轻量的 **macOS 桌面悬浮进度小窗 + `jindu` 命令行工具**，专为「**人只管看、AI 负责维护进度**」的工作流设计。

你平时只需把小窗贴在桌面一角，灵感来了在输入框随手敲一句回车；整理待办、拆解阶段、更新状态、记录暂停原因和生成周报，全部交给能执行命令行的 AI 助手（Claude Code、Codex 等）通过 `jindu` 自动完成。

---

## 核心特性

- **原生轻量，零依赖**：纯 Swift（AppKit + SwiftUI）编写，无需 Xcode 工程、无需第三方库，使用系统自带 `swiftc` 几秒编完。
- **并发安全读写**：悬浮窗与 `jindu` 命令行共用同一套 `Store.swift` 读写逻辑，带文件锁（防多窗口/多 AI 同时改写互相覆盖）、原子落盘，以及每天首次写入自动备份（保留最近 30 份）。
- **克制的片场风界面**：
  - 四个清晰状态：**拍摄中**（doing）、**筹备中**（todo）、**停机**（paused，强制填原因）、**杀青**（done，窗口默认收起且只看近 7 天）。
  - 进度条完全由真实拆解的阶段（steps）计算，不靠手拍百分比。
  - 无 Dock 图标，常驻菜单栏；支持「一直在最上面 / 贴在桌面」切换、收起成紧凑胶囊、拖动自动记住位置、跨屏自动拉回可见区。
- **可选「口令」速查模块**：配置一份 Markdown 表格即可在窗口内和菜单栏开启一键复制快捷提示词（点按直接复制，不抢当前输入软件焦点，文件改完自动热刷新）；不配置时自动隐藏，界面保持极简。

---

## 环境要求

- **系统**：macOS 14.0（Sonoma）及以上（支持 Apple Silicon 与 Intel Mac）
- **编译工具**：macOS Command Line Tools（无需安装完整的 Xcode）。如果本机未装，先在终端运行：
  ```bash
  xcode-select --install
  ```

---

## 快速开始

### 1. 克隆并编译安装

```bash
git clone https://github.com/chuanwan50-hue/jindu-memo.git
cd jindu-memo
sh build.sh
sh install.sh
```

`install.sh` 会完成三件事（不会删除或覆盖你已有的进度数据）：
1. 把应用复制到 `~/Applications/进度备忘录.app` 并立即打开；
2. 把命令行工具软链接到 `~/.local/bin/jindu`；
3. 注册开机自启（`~/Library/LaunchAgents/com.jindu.memo.plist`，也可在悬浮窗右上角 `⋯` 菜单随时开关）。

> 如果终端提示 `command not found: jindu`，请把 `~/.local/bin` 加入你的 `~/.zshrc`：
> ```bash
> echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
> source ~/.zshrc
> ```

### 2. 让你的 AI 助手接管进度维护

打开 [docs/ai-rules-template.md](docs/ai-rules-template.md)，把里面的规则模板复制到你的 `~/.claude/CLAUDE.md`（Claude Code）或 `~/.codex/AGENTS.md`（Codex）中即可。

之后你就可以直接这样协作：
- 在桌面悬浮窗顶部输入框随手敲一句大概，回车即进入「筹备中」并打上「待立项」标记；
- 在 AI 对话里说「梳理进度」，AI 自动整理标题、补下一步、拆阶段并汇报所有停机项目；
- 平时推进项目时，AI 自动用 `jindu update` / `jindu step` 更新进度，悬浮窗实时刷新；
- 周末说「出周报」，AI 跑 `jindu week` 基于真实记录生成复盘。

---

## `jindu` 命令行速查

```bash
# 查看列表与详情
jindu list                          # 查看未杀青项目
jindu list --all                    # 包含已杀青项目
jindu list --status 拍摄中          # 按状态筛选（片场词 / 中文旧词 / 英文码都支持）
jindu list --review                 # 只看待立项条目
jindu show <id|标题片段|--here>      # 查看详情与最近 20 条历史（--here 按当前目录匹配）

# 新建与更新
jindu add "视频剪辑流水线" --status 筹备中 --next "整理需求" --by Claude
jindu add "当前目录项目" --here      # 自动绑定当前工作目录
jindu update <条目> --status 拍摄中 --progress "初版已完成" --next "待验收" --by Claude
jindu update <条目> --status 停机 --reason "等外部接口审批"   # 停机必须写原因
jindu update <条目> --due 2026-12-01 # 支持 YYYY-MM-DD / MM-DD / 今天 / 明天 / 后天
jindu update <条目> --clear-due      # 清空截止日期
jindu update <条目> --star           # 标为重点（--unstar 取消）
jindu update <条目> --reviewed       # 仅清除「待立项」标记

# 阶段拆解（驱动悬浮窗进度条）
jindu step <条目> add "写核心模块"
jindu step <条目> done 1             # 序号从 1 开始；另支持 undo / rm

# 完结、删除与复盘
jindu done <条目> --note "验收通过" --by Claude
jindu rm <条目> --yes
jindu today                          # 挑出今天最该先做的 3 件事（延期/今天到期/重点/明天到期）
jindu week                           # 本周统计（杀青 / 新加 / 延期 / 本周未更新）
jindu week --last                    # 上周统计
jindu path                           # 打印当前数据文件路径
```

**退出码约定**：`0` 成功，`1` 参数或读写错误，`2` 未找到或标题片段命中多条（会列出候选供指定 ID）。

---

## 选配：开启「口令」速查模块

如果你有很多给 AI 用的自定义触发词或提示词口令，可以把示例文件复制过去开启只读速查区（不配置时窗口会自动隐藏该区，不占空间）：

```bash
mkdir -p ~/.config/jindu
cp examples/kouling.example.md ~/.config/jindu/kouling.md
```

- 按标准 Markdown 表格编辑 `~/.config/jindu/kouling.md`，保存后悬浮窗与菜单栏菜单自动刷新；
- 标题包含「常驻」「快捷」或「调度」的分组会固定显示在顶部和收起态胶囊下方（点按首击直接复制到剪贴板，不打断你在其他软件里的输入焦点）；
- 如需自定义文件路径，可设置环境变量 `JINDU_KOULING_FILE`。

---

## 数据存储、测试与卸载

- **数据文件**：默认存在 `~/Library/Application Support/进度备忘录/进度.json`（可通过环境变量 `JINDU_FILE` 临时指向其他测试文件，不触碰真数据）。
- **每日备份**：同目录下 `备份/进度-YYYY-MM-DD.json`，自动保留最近 30 天。
- **运行自测**（全部在系统临时目录中隔离执行，不触碰真实数据）：
  ```bash
  sh tests/test_cli.sh
  sh tests/test_kouling.sh
  ```
- **卸载**（移除应用、命令链接和开机自启，**保留你的数据文件**）：
  ```bash
  sh uninstall.sh
  ```

---

## 目录结构

```text
.
├── Sources/
│   ├── Store.swift          # 数据结构、文件锁、读写、备份与排序规则
│   ├── CLI.swift            # jindu 命令行解析与子命令实现
│   ├── Kouling.swift        # 可选口令速查表的 Markdown 解析器
│   ├── AppMain.swift        # macOS 悬浮窗、菜单栏与交互视图
│   └── main.swift           # 程序入口（窗口 / --cli / --quit）
├── Resources/               # 应用图标与菜单栏图标
├── docs/
│   └── ai-rules-template.md # 给 Claude Code / Codex 的通用协作规则模板
├── examples/
│   └── kouling.example.md   # 口令速查表示例
├── tests/
│   ├── test_cli.sh          # 命令行与并发锁集成测试
│   └── test_kouling.sh      # 口令解析与未配置静默隐藏测试
├── build.sh                 # 本机无 Xcode 编译脚本
├── install.sh               # 安装与开机自启脚本
├── uninstall.sh             # 卸载脚本
└── LICENSE                  # MIT License
```

## License

[MIT](LICENSE)
