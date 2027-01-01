# 引擎网页控制台（`cambium web`）实拍

2027-01-02 批（用户：「给引擎制作一个网页版的交互界面，只给引擎用的」）。全部为 headless Chromium
（Playwright 缓存里的 Chromium 1148）在隔离 store（`DEEPGIT_HOME` 指向临时目录，两个演示仓库
`demo` / `demo2`，带多周提交、分支、文档与里程碑）上的真实页面截图，1440×1040。

复现：`cambium web --port 47901` 起服务，浏览器打开 `http://127.0.0.1:47901/#/...`；
`src/cli/web_test.cj` 覆盖服务端解析、安全边界与真实 store 上的读写路由。
驱动的每一页都断言 `#view`/`#tabBody` 有内容，并收集 `Runtime.exceptionThrown` / console error / Log error：
**全程 0 条**。

- `01-overview.png` — 总览：项目 / 分支与工作面 / 里程碑 / 语言四张卡、项目脉搏、里程碑、语言分布
- `02-projects.png` — 项目列表（卡片 + 引导去 CLI add/scan 的提示）
- `03-status.png` — 项目 · 状态（headline + attention + 元信息 + 分支进度表）
- `03-milestones.png` — 项目 · 里程碑（新增表单 + 状态标签 + 完成 / 放弃 / 重开 / 删除）
- `03-journal.png` — 项目 · 日志（分支 / 条数过滤 + 窗口耗尽 / 坏行披露）
- `03-docs.png` — 项目 · 文档（README / AGENTS 原文）
- `05-graph-arch.png` — 项目 · 图谱（点「生成图谱」后：回执卡片 + iframe 嵌入架构图谱）
- `06-velocity.png` — 速度（周柱状图：斜纹 = 本周未完；7 / 28 天环比与趋势）
- `07-actions-result.png` — 项目 · 操作（track 执行后：toast + 结果卡片 + 原始 JSON）
