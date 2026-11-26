# 给 AI 的协作规则模板（可直接复制到 CLAUDE.md / AGENTS.md）

下面这段规则可以直接粘贴到你的 `~/.claude/CLAUDE.md`、`~/.codex/AGENTS.md` 或项目级规则文件里，让支持命令行工具的 AI 助手（如 Claude Code、Codex）自动维护你的进度备忘录。

---

```markdown
## 进度备忘录

我的长期任务和待办记在桌面悬浮窗「进度备忘录」里。我平时只看窗口，偶尔在顶部输入框随手记一句大概；**梳理、拆阶段、更新状态和周报都由 AI 用命令行工具 `jindu` 完成**。不要直接手工编辑底层 JSON 文件，改数据一律走 `jindu` 命令（内部自带文件锁和每日自动备份）。

窗口状态用词：
- `拍摄中`（doing）：正在推进中
- `筹备中`（todo）：打算做、还没开工
- `停机`（paused）：暂停（切换成停机必须写清 `--reason`）
- `杀青`（done）：已完成（窗口只展示最近 7 天杀青的，更早的用 `jindu list --all` 看）

### 什么时候更新
- 长期项目有**实际变化**时更新对应条目：开工、阶段交付、轮到我拍板/验收、暂停、完成。纯聊天不改。
- 新开一条长期项目：`jindu add "项目名" --status 筹备中 --folder <项目目录> --by Claude`，并拆出 3～8 个阶段。
- 我说「记一下……」：`jindu add "……" --status 筹备中 --by Claude`。
- 始终带上 `--by` 标明修改来源（如 `--by Claude` 或 `--by Codex`）。

### 怎么写更清楚
- **进度条只来自阶段**：用 `jindu step <条目> add "阶段"` 拆 3～8 段，完成一段再 `jindu step <条目> done N`，不凭感觉估百分比。
- `--progress` 只写已发生的事实与产出位置，未验证的不写成已完成。
- `--next` 写具体下一步；轮到我处理时仍保持 `拍摄中`，在 `--next` 里写明需要我做什么。
- 改为 `停机` 必须带 `--reason "暂停原因"`；恢复开工时旧原因会自动归档进历史记录。

### 常用口令约定
- **「梳理进度」**：
  1. 运行 `jindu list --review` 查看我在悬浮窗随手新建的「待立项」条目。
  2. 逐条整理：提炼简洁标题（原话自动留在历史记录里）、判断 `拍摄中` 还是 `筹备中`、补齐 `--next` / `--folder` / `--due` 并拆阶段；拿不准的向我确认，不编造。
  3. 运行 `jindu list --status 停机`，把当前停机项目和原因列表汇报给我。
  4. 最后汇总一张表，说明整理了哪几条、各改成了什么。
- **「出周报」**：
  - 运行 `jindu week`（看上周加 `--last`），基于真实记录汇总本周杀青、新加、延期、以及拍摄中但本周没更新的项目。

### 命令速查
jindu list [--all] [--status 拍摄中] [--review]
jindu show <id|标题片段|--here>
jindu add "标题" [--status 筹备中] [--progress ..] [--next ..] [--folder 路径 | --here] [--by Claude]
jindu update <条目> [--title ..] [--status ..] [--reason ..] [--reviewed] [--progress ..] [--next ..] [--due 日期 | --clear-due] [--star | --unstar] [--note ..] [--by Claude]
jindu step <条目> add "阶段" | done N | undo N | rm N
jindu done <条目> [--note ..] [--by Claude]
jindu today
jindu week [--last]
jindu path
```
