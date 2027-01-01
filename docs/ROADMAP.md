# Cambium Engine（Sylva 家族）— 路线图与现状

> **定位**：AI 无关的确定性项目群进度内核 + 代码事实引擎。引擎只回答「事实是什么」和
> 「能做什么」；判断与表达由上层（Canopy / MCP 宿主 / 任意 agent）完成。
>
> **版本节奏**：按能力批次发 minor（0.x），1.0 为 API 冻结的稳定版。
>
> **跨平台**：macOS arm64、Linux x64 已随 release 发版 → Windows x64 → 鸿蒙 PC。

**已发版**：`v0.1.0`（2026-10-07）· `v0.2.0`、`v0.2.1`（2026-10-20）。
**v0.3.0** 的代码在 `feat/conf-join`（置信度 × 索引 × 热力图协同）与 `feat/skill-docs`（叠在前者之上：
skill / 帮助 / 文档 / 版本 + 索引查询补丁）两条分支上，**尚未打 tag 发版**——打 tag 即触发公开发版，
这一步留给维护者。内容：代码索引 schema v2 与 `index` 命令、MCP 九个 `index_*` 工具、skill 面向索引重写、
疑点挂符号键、渲染过期校验、热力图定位串、扫描器三处缺陷与假自环的修复。

**置信度的可信度**（2026-11-27 评估，[docs/dendro-confidence-assessment.md](dendro-confidence-assessment.md)）：
现在的分数是结构性疑点的密度，权重手填、没有带标注的验证。评估按影响排了序——罚分在 400 条上限之后封顶
（仓库越大分越高）、分析覆盖不足时分数照常给、罚分被实测精度接近 0 的类别主导、没有「分数凭什么可信」的度量回路——
并给出四阶段路线（止血 → 度量回路 → 模型 → 产品化），每条带验收判据。**只评估，未动评分逻辑。**

---

## 已交付（原路线图之外、实际先做了的）

| 能力 | 入口 | 状态 |
|---|---|---|
| 项目群进度内核：注册 / 扫描 / 浅更新 / 深更新 / 追踪 / 里程碑 / 进度日志 / 仪表盘 / 报告 | `list` `add` `scan` `status` `track` `update` `deep` `journal` `milestone` `dashboard` `report` | 已发版 |
| 文档生成与完整性校验（README / AGENTS / CLAUDE 的托管区域） | `update --docs` `deep` `docs` `verify` | 已发版 |
| git 安全操作与 post-commit 钩子 | `git <pull\|push\|commit\|stash\|unstash\|fetch>`、`hook <install\|uninstall\|status>` | 已发版 |
| agent 三件套 | CLI（`--json`）/ `cambium mcp`（38 个工具）/ `cambium skill` | 已发版，持续补 |
| 代码图谱（符号索引 / 关系树 / 影响面）+ SQLite 图库 | `graph overview\|tree\|symbol\|impact`、`graph db` | 已发版 |
| 架构图（模块聚合 / 分层判定 / 泳道布局 / Canvas 交互图） | `arch gen\|update\|query`、`graph arch --format …` | 已发版 |
| 代码置信度（确定性疑点）+ 置信度库 + 热力图 | `cambium dendro gen\|query\|db`、`render index --confidence` | 已发版 |
| 补丁级置信度三层（算法信号 / agent 复核 / 合并） | `cambium dendro patch\|merge`、MCP `dendro_patch_confidence` / `_merge` | 已发版 |
| **代码索引 v2**：成员级符号、调用点、稳定 id、9 个 `index_*` 工具 | `index gen\|update\|overview\|search\|query\|file\|refs\|impact\|grep` | v0.3.0（未发版） |
| **置信度 × 索引 × 热力图协同**：疑点带符号键（与索引同键）、孤儿与幻觉调用吃解析后的调用点、渲染过期校验、热力图定位串与复制 | `confidence gen\|query`、`render index --confidence` | v0.3.0（未发版） |
| **品牌升级 Sylva**：引擎 Cambium（命令 `cambium`，旧名 `moongit` / `deepgit` 留软链）、置信度剥离成引擎内独立包 **Dendro**（`src/dendro`，命令 `cambium dendro …`、MCP `dendro_*`，旧名全是别名）；数据面身份不变 | `cambium dendro …`、`cambium version` | v0.3.0（未发版） |
| **图谱产物嵌入模式 + 嵌入尺寸融合**：宿主声明配置后产物收拢外壳、改走宿主主题与控件尺寸；嵌入时按视口排布（架构图泳道折行、热力图按区域选列 / 色带包卡 / 通栏底条），视口变化重取景；`arch.json` 带 `geo`，旧形状自愈重建 | `render index\|arch`（产物自带，模板 3） | v0.3.0（未发版） |
| **本地网页控制台**（2027-01-02，只给引擎自己用）：内嵌单页（总览 / 项目七页签 / 速度）+ 同源 JSON API；只绑 `127.0.0.1`、无 CORS、Host/Origin/Content-Type 校验；读写复用 CLI 同一批 payload 构造点与核心函数；图谱 iframe 嵌入 | `cambium web [--port N] [--open]` | 已完成（不变量 173） |

---

## 代码索引线 · 本轮没做、下一步做的

按「对 agent 定位代码的影响」排序：

| # | 项 | 现状 | 要做到 |
|---|---|---|---|
| I.1 | **属性 / 字段索引** | 只索引函数与类型（7 种 `kind`），字段不出现在 `nodes` | 字段 / 属性作为符号入表，带所属类型 |
| I.2 | **真增量** | `index update` 是探针增量：源没变跳过，变了**整库重建** | 按文件增量解析，只重算变过的文件与其调用点 |
| I.3 | **接收者类型解析** | 接收者调用按裸名解析，`resolved` 边可能误连（探针上 1508 条里 815 条的证据来自带接收者的调用） | 至少对「本文件 / 本类型内可见的成员」做类型感知解析 |
| I.4 | **孤儿检测的证据升级** | 「被引用」仍是名字级（裸名在任意非声明处出现），同名不同物会漏报 | 在不把「当类型用 / 按名引用的槽函数 / 字符串插值里的调用」误判成孤儿的前提下收紧 |
| I.5 | **两遍词法扫描合一** | 成员级扫描器与 `build.cj` 的引用遍各有一套口径，偶有不一致 | 一遍扫描产出带分类的 token 流，图谱 / 引用 / 未解析 / 架构引用都从它取 |
| I.6 | **MCP `outputSchema`** | 只有 `inputSchema`；返回形状靠 `structuredContent` 与描述文字约定 | 给每个工具声明 `outputSchema` |
| I.6b | **一行多声明** | 扫描器一行只记一个符号起点，同一行闭合括号之后的声明不记 | 逐段扫描一行内的多个声明起点 |
| I.7 | **跨编辑恒定的符号身份** | 稳定 id 含行号，代码挪了行就变 | 增加按 `qual` 的别名查找（已在 `index query` 支持限定名），文档明示 id 的有效期 |
| I.8 | **带接收者的未解析调用入疑点** | `unresolved-call` 只报自由调用 | 接收者是工程内类型时，未解析的成员调用才报——需要 I.3 |
| I.9 | **macOS 客户端接入 `index_*`** | 引擎侧 CLI 与 MCP 就绪；macOS 客户端 AgentCore 未接入 5 个查询工具 | 客户端工具循环接入 |
| I.10 | **Linux 环境红夹具跨平台化**（2027-01-01 已修） | 最后一条（`chflags`）改为：没有 `chflags` 的平台把 agent 文档放进单独目录、锁目录写权限；macOS 分支不动。Linux 全量 837/837 全绿 | — |
| I.11 | **两份工具清单并表** | MCP 与 `tools --json` 现行工具名只有 23 个同名 | 并表要动客户端分发表，另起一轮 |
| I.12 | **未解析调用的精度**（2026-11-27 已按实测降权） | `unresolved-call` 只是「全仓没有该名字的裸调用」：框架密集的工程上抽 20 条 0 条是真的编造 API。准确性批已做：权重 8 → 3、本文件认识的名字（局部函数 / lambda 绑定 / 函数类型参数 / 枚举项 / 显式 import / `Type name(` 声明）不报；剩余在 deepDolphin 136 条里 1 条查实 | 要再提精度需要框架 / 依赖名单或类型信息；在那之前按 README 写明的口径转述 |
| I.13 | **嵌套函数与 lambda 入表** | 不入符号表：里面的调用挂在最外层函数上；它们的定义行曾因此被当成幻觉调用 | 作为成员级符号入表，带所属函数 |
| I.14 | **行中开的块注释跨行跟踪** | `int x; /**< 说明` 换行续写：续行在提及证据里仍算代码 | 剥注释统一走带状态的那一份（与 I.5 一起做） |
| I.15 | **卷可达性预检**（2027-01-01 已修） | 首探 1.2s 超时后放宽到 4.8s 重试一次，两次都超时才判「持续阻塞」并缓存 60 秒；有超时史的路径只探一次（`AGENTS.md` 不变量 169） | 子进程探法**有意保留**：挂起的网络卷上进程内 stat 会卡死整个引擎。原「用文件系统调用代替子进程」不做 |
| I.17 | **payload 读取性能**（2027-01-01 上下半场都已修） | 解码不再是瓶颈：`fromUtf8Lossy` 先试严格的 `String.fromUtf8`（不变量 168）。gameflow（18MB）`render index` 7.8–8.3s → 3.8–3.9s、`render arch` 1.1–1.4s → 0.8–0.9s，产物 md5 不变。**下半场（同日）**：先分段量——复用路径 5.9s 里 `Json.parse` 占 98%（读文件 27ms、自愈 20ms、复用判定 80ms），热点在解析器自身：重复键查重的线性扫描（6344 键的对象 O(k²)，约 4.5s）+ 字符串逐字节追加。改成哈希索引 + 整段切片（不变量 172）后同一条命令 user 5.9s → 2.0s、wall 4.1s → 1.45s；`render arch` 0.36s | 剩下的约 1.4s：字符串仍要逐串切片 + 建树（45 万个值），`peek/bump` 的 `Option` 770 万次——要再快得换 payload 形状（分块 / 二进制化），属设计轮 |
| I.16 | **`emit sig(` 被当成声明** | Qt 信号发射行被扫描器当成声明（探针上造成一处假符号） | 识别 `emit` 关键字 |
| I.18 | **职责视图泳道标签的对比度**（2026-11-28 已修） | 标签曾拿 `ROLEPAL.dark` 的角色色当文字色，浅色皮肤下七档是 1.44–2.20:1 | 宿主给 `roleCols` / `roleTextCols`（令牌派生，按自己那条泳道保底 4.5），无宿主值回落自带色板；`AGENTS.md` 不变量 162 |

---

## 2027-01-01 引擎强化批（用户：「先规划，再强化」）

选批原则：**价值 ÷ 风险**，每批独立提交、判据先行、负控真红。先摸清代码事实再定（四路只读侦察：
I.15 / I.17 / 1.1·1.2 / 扫描器三件），下面的「做法」都写在实际代码上，不是照 roadmap 的「要做到」抄。

| 批 | 项 | 做法（定案） | 判据 / 负控 | 状态 |
|---|---|---|---|---|
| 0 | （计划外）基线里的日期炸弹 | 基线 811/814：除已知环境红外，`testMilestoneOverdue` / `testMilestoneProgressWithoutRepo` 把「未来」写死成 `"2027-01-01"`，到期当天即红；同款 8 处（含 `progress.cj` 两条 2030 起爆）。加 `dateFromToday(n)`，夹具全改相对今天；源码守卫钉住「断言未来的用例体里不许有不早于今天的日期字面量」（`AGENTS.md` 不变量 167） | 守卫负控：改回字面量 → 红；日历往返 1900–2100 逐日 | 已完成 |
| A | I.17 解码快速路径 | `fromUtf8Lossy` 先试 `String.fromUtf8`（实测**严格**：overlong / 代理区 / 越界 / 截断 / 孤立续字节 14 组全抛异常），非法输入回落到原逐码点实现（保留为对照 `fromUtf8LossySlow`）。合法输入一次成型，非法输入逐字节不变 | 差分判据：边界码点 + 每类非法序列 + 定长伪随机字节串，新 ≡ 对照；性能判据：5MB 快路径 ≤ 慢路径 1/5（本机实测约 1/100）。负控：摘掉快速路径 → 性能判据红；丢末字节 → 差分红。真命令：gameflow `render index` 7.8–8.3s → 3.8–3.9s，`--force` 产物 md5 一致 | 已完成 |
| B | I.15 卷可达性预检 | **一次超时 ≠ 不可达**：没有超时史的路径超时后放宽预算重试一次，重试成功即可达；两次都超时才判「持续阻塞」并缓存 60 秒。有超时史的路径只探一次（macOS TCC 场景的等待不翻倍）。不动白名单式的子进程探法（ hung mount 只能靠子进程隔离）。顺带纠正「超时子进程会泄漏」的过时注释（`execCapture` 现已 `terminate(force)`），超时提示补非 macOS 成因 | PATH 上放假 `stat` 脚本端到端打：瞬态超时 → 重试成功；持续超时 → (false, true) 且第二次走缓存；路径不存在（rc≠0）→ 不重试；有超时史只探一次。负控四处全真红。夹具教训：假 stat 里要 `exec sleep`，否则孤儿 sleep 攥着管道让每条用例白等 2–5 秒 | 已完成 |
| C | 1.2 速度追踪 `velocity` | 只读新命令：按周（ISO 周）/ 按月提交数、近 28 天逐日序列、7 天与 28 天环比 + 趋势；一次 `git log --all --since` 取窗口，条数封顶并披露截断。CLI `velocity` + MCP `get_velocity` + `tools --json` 三处同步（不变量 142 / 170）。分桶是注入「现在」的纯函数 | 分桶判据（固定「今天」钉周 / 月 / 日三窗口每个边界、跨年 ISO 周、自定义周窗口）；恒发键集 + 未知 -1；真实仓库上的截断披露；CLI 用法错误与退出码；MCP 同构造点 / 严格取参 / 只读注解。负控六处全真红（含判据先抓到的 ISO 周锚点错误）。`AGENTS.md` 不变量 170 | 已完成 |
| F | I.17 下半场 · JSON 解析器 | 先量再定：复用路径 5.9s 里 `Json.parse` 占 98%，而侦察时猜的三个靶子（arch.json 解三遍 / 旧产物读两遍）量出来合计不到 100ms——**猜错了**。真热点两处：`object()` 的重复键查重每收一键线性扫一遍（6344 键 ⇒ 约 2000 万次比较）；`string()` 每个 ASCII 字节 `Rune(c).toString()` 再 append。改成哈希索引查重（表示不变）+ 无转义字符串整段切片、有转义的成段追加。顺带：`renderIndexCore` / `renderArchCore` 复用时不再把旧产物读第二遍（量过：只省 ~15ms，留它是因为判定与回执本就该用同一份读入） | 判据：解析结果与独立编码器互逆（3000 个确定性样本 × 原样 UTF-8 / 全 \uXXXX，键与值都核，外加手写边界与坏输入）；多键对象比线性扫描对照快 5 倍以上；1MB 字符串密集文档的解析 ≤ 读同一文本最小代价的 25 倍（旧 47 倍、新 14 倍）。负控三处真红（线性扫描加回去 / 旧的逐字节扫描器 / 改坏一个转义）。`AGENTS.md` 不变量 172 | 已完成 |
| E | （计划外）项目引用收紧 | `findProjectIn` 的四级弱引用（上级目录 / 末级目录名 / 大小写不敏感 / 名称子串）改为**必须唯一命中**，多个命中抛 `USAGE` 列出全部候选；**路径子串那一级拆掉**；名称子串至少 2 字符；相对路径按 cwd 解析一次接住 `repos/dup` 这种写法；末尾斜杠视为同一引用。精确引用（id / 全名 / 精确路径）不变。`AGENTS.md` 不变量 171 | 纯函数判据两条 + 行为级 `remove vtes` 一个都不注销；负控四处真红（第一个命中 / 路径子串 / 最短长度 / 末尾斜杠）。全量 840/840 | 已完成 |
| D | I.10 Linux 环境红 | `chattr +i` 要 root，不可用；改为把 agent 文档放进 `docs-ro/`（经 `agentDocCandidates`）并锁该目录的写权限——`writeFileAtomic` 在同目录建不出临时文件即写失败，README 照常写成。macOS 分支（`chflags`）一字未动 | Linux 绿；负控：写失败改成就地抛（原缺陷）→ 红；不锁 → 红。macOS 本轮未实跑 | 已完成 |

**侦察时撞见的既有隐患**：
- **项目引用的子串兜底**（已按批 E 收紧，不变量 171）：`findProjectIn` 最后一级原来是「项目名或路径**包含**该串即命中、
  第一个命中即返回」。任何被误当成项目名的字符串（漏登记的带值 flag 的值、手滑的位置参数）都可能命中一个不相干的项目——
  读命令只是看错对象，`update` / `deep` / `remove --purge` 是写错对象。现在是弱引用必须唯一命中，歧义报错列出候选。
- **同名项目**（没改）：`add` 不查重名，两个项目同名时全名仍是第一个。名字的唯一性该在注册侧解决，不在解析侧猜。

**本轮明确不做（记下理由，免得下一轮重新纠结）**：
- **1.1 进度差分 `diff`**：`progress.json` 是单槽原子覆盖，没有快照历史可差（journal 只有每次运行的增量）。
  要先定「留存几份、何时留、回滚（2.8）怎么用它」，属设计轮，不塞进强化批。
- **I.6b 一行多声明**：要动 `braceLine` 的 pending / 栈状态机（一行最多一次 `detect` 是它的基本假设），只影响压成一行的代码；
  行号、`endLine`、列号都按行记，分段后要全量复核。另起一轮。
- **I.14 行中块注释**：`build.cj` 的提及遍**故意**保留字符串内容（字符串里的调用算引用，防孤儿误报），
  所以才没用 `stripCode` 的输出；要修得写一个「去注释、留字符串」的带状态剥法，与 I.5 一起做。
- **I.16 `emit` 残留**：常见形态已有两条判据钉着（`testEmitLineIsNotASymbol` / `testTopLevelInitialiserIsNotAFunction`）；
  「探针上那一处」的形态要在真实 C++ 仓库上找到才能定判据，不凭猜测改扫描器。

---

## 2027-01-02 引擎网页控制台批（用户：「给引擎制作一个网页版的交互界面，只给引擎用的」）

| 批 | 项 | 做法（定案） | 判据 / 负控 | 状态 |
|---|---|---|---|---|
| G | 本地网页控制台 `cambium web` | 新增 `src/cli/web.cj`（HTTP/1.1 + 路由 + 安全边界）+ `src/cli/webui.cj`（内嵌 HTML/CSS/JS）：`cambium web [--port N] [--open]`，默认 `127.0.0.1:7777`。只绑回环（`IPSocketAddress("127.0.0.1", port)`）；Host 必须回环、无 CORS、POST 校验同源 Origin / `Sec-Fetch-Site` / `application/json`；页面三资源内嵌、无外链、CSP `default-src 'none'`；无磁盘静态路由。只读接口复用 CLI payload 构造点（抽了 `statusEnvelope` / `milestoneListEnvelope` / `journalJsonEnvelope` / `multiProjectEnvelope` 四个共用函数），写接口直接调 `runUpdate` / `runDeep` / `runTrack` / `runGitOp` / `addMilestone` / `setMilestoneStatus` / `removeMilestone` / `renderIndexCore` / `renderArchCore`。页面覆盖：总览、项目（状态 / 里程碑 / 日志 / 文档 / 提交 / 图谱 / 操作）、速度（周柱状图 + 7/28 天环比）。不是客户端契约，客户端仍只走 CLI + MCP；没有 MCP 工具/`tools --json` 条目 | `src/cli/web_test.cj` 8 条：请求解析（GET/POST/不完整/超限/非法）、查询串 UTF-8 解码、Host/Origin/Content-Type/方法拒绝、页面自包含与 CSP、JS 引用的每个 `/api/*` 在服务端有字面量、`web` 非法参数在绑定前 USAGE、真实 store 上每条读写路由与错误码（404/400/坏 body）。lint 改为 `__lintNetworkApisStayInWebConsole`：socket API 仅豁免 `src/cli/web.cj`，该文件禁 `0.0.0.0` / `listen(`，正向钉住 `WEB_BIND_HOST = "127.0.0.1"` 与 `TcpServerSocket(bindAt: webBindAddress(`，保留无 `cmdServe`、有 `case "web"`。负控真红：绑定改非回环 / 删 Origin 校验 / 删 Content-Type 校验 / 页面加外链 → 对应判据红 | 已完成 |
| G-NC | 负控与验证 | 负控四处全真红（见左）；真机：built binary 在隔离 store 上用 curl 走通全部读写接口与四处安全拒绝（badhost 403 / evilorigin 403 / textplain 415 / goodorigin 200），headless Chromium 驱动全部视图与交互（图谱生成、快照）**零 console 异常**，逐页截图归档 `docs/web-console/` | 全量门禁（隔离 `DEEPGIT_HOME` 的 `cjpm test --parallel 1`）**851/851 全绿**（cli 146 / flow 103 / util 115 / kernel 288 / dendro 117 / graph 82）；负控 4/4 真红（绑 0.0.0.0 → lint 红；删 Origin 校验 → 403 断言红；删 Content-Type 校验 → 415 断言红；页面加外链 → 自包含断言红） | 已完成 |

**取舍与已知边界**：
- **串行处理请求**：本地单用户；代价是 `deep` / `render index` 执行期间其它标签页请求排队（接受）。
- **控制台文案只有中文**（v1）：引擎 `config.language=en` 时数据层按英文出，但页面壳的标签仍是中文；记入后续项，不假装已多语言。
- **没有鉴权**：只绑 `127.0.0.1`，但同机其它用户/进程仍可访问该回环端口——与「任何能跑 `cambium` 命令的本机用户」同一信任边界；不要把它当受保护服务暴露（不提供 `--host`）。
- **写操作范围**：update / deep / track / git（status/pull/push/commit/stash/unstash/fetch）/ milestone / render / 图谱生成；**add / scan / remove 仍需 CLI**（页面空状态给出命令提示）。
- **不做**：keep-alive / WebSocket / 并发连接池 / 前端框架与构建链（纯字符串 + 原生 fetch；JS 不用模板字符串以避开 Cangjie 字符串插值）。

---

## 原路线图条目的现状

### Phase 1 — 数据深度与可靠性

| # | 特性 | 现状 | 说明 |
|---|---|---|---|
| 1.1 | 进度差分 `diff` | 未做 | 两次快照之间的结构化 delta |
| 1.2 | 速度追踪 `velocity` | **已交付**（2027-01-01） | `cambium velocity [项目…] [--weeks N] [--json]` + MCP `get_velocity`：ISO 周 / 自然月提交数、近 28 天逐日、7 / 28 天环比与趋势、完整周期均值；`AGENTS.md` 不变量 170。客户端的「仪表盘速度曲线图」待接 |
| 1.3 | 子进程生命周期管理 | **已交付** | `execCapture` 超时路径杀子进程（util/exec.cj 的用例组） |
| 1.4 | 并发 serve | **已废弃（并发）**；单线程只读/写串行控制台以 `cambium web` 形态部分替代（2027-01-02） | 给客户端用的 HTTP API 不回来；`cambium web` 只绑 127.0.0.1、给人在浏览器里用，串行处理请求（不变量 58 / 173） |
| 1.5 | Linux x64 二进制 | **已交付** | release 流水线产出 `cambium-<tag>-linux-x64.tar.gz`（`AGENTS.md` 不变量 140） |
| 1.6 | 数据导出 `export` | 形态变了 | 没有独立的 `export` 命令；每个命令都有 `--json`，`report --out` 导出 Markdown |
| 1.7 | registry v2 | 部分交付 | 项目群（group）与标签（tags）已有；排序权重未做 |
| 1.8 | 进度历史 HTTP API | **已废弃**（HTTP 形态） | 数据在 `journal` / MCP `get_journal` 里；没有面向客户端的 HTTP 端点（本地网页控制台的 `/api/journal` 是页面私有接口，不变量 173） |

### Phase 2 — 动作扩展与自动化

| # | 特性 | 现状 | 说明 |
|---|---|---|---|
| 2.1 | watch 模式 | 部分交付 | post-commit 钩子 → `track` 已有；inotify / fsevents 监听与定时 update 未做 |
| 2.2 | 分支生命周期 | 未做 | 现有 git 操作是 pull / push / commit / stash / unstash / fetch |
| 2.3 | 多根扫描 | **已交付** | `scan [根目录…] [--depth N] [--git-only]` |
| 2.4 | webhook 通知 | 搁置 | 向外发 HTTP 与「不跨网络 / 只绑回环」红线冲突；由上层（MCP 宿主 / 客户端）在 update 后自行通知 |
| 2.5 | 查询语言 | 未做 | — |
| 2.6 | 模板系统 | 未做 | — |
| 2.7 | Windows x64 二进制 | 未做 | — |
| 2.8 | 进度快照回滚 | 未做 | 只有备份保留（`update.backupKeep`），没有回滚命令 |

### Phase 3 — 协作与远程

| # | 特性 | 现状 | 说明 |
|---|---|---|---|
| 3.1 | 远程同步协议 | 未做 | — |
| 3.2 | 团队聚合 | 未做 | — |
| 3.3 | review 工作流 | 未做 | — |
| 3.4 | Web Dashboard | **已交付（引擎控制台形态，2027-01-02）** | `cambium web`（`src/cli/web.cj` + `webui.cj`）：绑定 127.0.0.1 的本地单页控制台（总览 / 项目 / 速度 / 图谱 iframe / 操作）；不是客户端契约面（不变量 173） |
| 3.5 | OpenAPI 规范 | **已废弃** | 没有对外 HTTP API 可描述（`cambium web` 的 `/api/*` 是页面私有接口、无稳定性承诺）；对外契约是 CLI `--json` 与 MCP |

### Phase 4 — 生态与智能（未开始）

| # | 特性 | 说明 |
|---|---|---|
| 4.1 | 插件系统 | 自定义命令注册；自定义数据源（Jira / GitHub Issues） |
| 4.2 | IDE 扩展 | VS Code 扩展（读引擎 MCP）；JetBrains 插件 |
| 4.3 | AI agent 框架 | 引擎内置轻量 agent 循环（可选启用）；引擎仍不绑定 LLM |
| 4.4 | 指标插件 | 测试覆盖率趋势 / 复杂度趋势 / 构建成功率 |
| 4.5 | 自定义仪表盘 | 用户定义布局 |
| 4.6 | API 冻结 | 1.0 冻结 CLI 参数名 / JSON 键名 / MCP 工具签名；后续只增不改 |

---

## 客户端跟进（Canopy 对应表）

| 引擎能力 | Canopy 需要的 |
|---|---|
| 疑点符号键 / 渲染过期校验 / 热力图定位串（v0.3.0） | CMP 客户端已接：镜像补符号键、置信度页显示限定名、快照过期自愈（渲染后读到过期回执就补生成快照再重绘）；macOS 客户端尚未同步 |
| 代码索引 v2（`index_*`） | AgentCore 接入查询工具；热力图按定位串跳转 |
| 1.1 进度差分 | 详情页「变化」tab |
| 1.2 速度追踪（已交付） | **周柱已接**（2027-01-01，客户端 `16dbb6a`）：综合预览「提交速度」卡按 `weeks[]` 画，多仓库按周键对齐求和，均值只算完整周，未满周半透明 + 「本周未完」，-1 显示「?」，读不出的仓库单独计数。`months[]` / `perDay[]` / 28 天环比客户端模型已接、还没画——速度曲线页待做 |
| 1.6 数据导出 | 工具栏导出按钮 |
| 1.7 registry v2 | 侧栏项目分组（排序权重落地后补自定义排序） |
| 2.1 watch 模式 | 设置页实时开关（inotify / 定时部分） |
| 2.2 分支生命周期 | 看板卡片分支操作 |
| 2.5 查询语言 | 搜索栏表达式模式 |
| 2.8 快照回滚 | 撤销按钮 |
| 3.1 远程同步 | 同步设置 + 冲突展示 |
| 3.2 团队聚合 | 团队页 |
| 4.1 插件 | 插件管理页 |

---

## 不做的事（Negative Space）

| 不做 | 理由 |
|---|---|
| 内置 LLM 调用 | AI 无关是核心架构决策；AI 在客户端 / 插件层 |
| 云服务 | 本地优先是核心价值；远程同步是协议不是服务 |
| 实时协作编辑 | 不是 Google Docs；进度是「事实记录」不是「文档编辑」 |
| Windows ARM64 | 需求不明确；先覆盖 x64 |
| 给客户端 / 机器的 HTTP 服务端 | 不做：客户端用 CLI 子进程、agent 用 MCP(stdio)。唯一例外是引擎自带、只绑 `127.0.0.1`、只给人用的本地网页控制台 `cambium web`（不变量 173）；`cambium serve` 与 `/api/*` 对外契约仍然没有 |

> **更正一条旧记录**：本表原来写着「内置数据库（SQLite 等）——不做」。
> 自 2026-10-13（v0.2.0 之前）起，图库与置信度库就是单文件 SQLite
> （`graph db` / `confidence db` / `codegraph.db`，经系统 `libsqlite3`）。
> 红线守住的其实是三件事：**不引入数据库服务、不引入第三方仓颉包**（走系统 `libsqlite3`）、
> **JSON 仍是默认的出口形状**（SQLite 只作为可选的单文件落盘，给要自己写 SQL 的 agent）。
> 那一行与事实相反，删去；留这条说明，免得后来者按旧表去「纠正」现有实现。
