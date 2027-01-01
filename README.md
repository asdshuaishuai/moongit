# Cambium Engine

**基于 git 历史的本地项目群进度引擎（跨平台核心，AI 无关）。**

> 仓颉内核零第三方库依赖；发行包另带一个**独立进程**的 OpenCodeReview 委托 sidecar
> （只在 `cambium dendro delegate` 下调用，见「委托式代码审查」），不链接进引擎、不调用 LLM。

AI 开发时代，最容易丢失的不是代码，而是**进度和文档**——人和 AI 都会忘记「这个分支做到哪了」「README 是否还准」。
Cambium Engine 用 git 自己的历史回答这两个问题：

- **记录进度现状（按分支）**：每个分支做到哪、停滞多久、是否已合并，存进全局进度库。
- **浅更新**：`git pull --ff-only` + 进度快照；默认不改写文档，显式 `--docs` 才写托管区域。
- **深度更新文档**（手动触发）：先 pull，再同步 README 与 agent 文档；缺失的根级规范文件 `README.md` / `AGENTS.md` / `AGENT.md` / `CLAUDE.md` 会直接创建。agent 可通过 `--agent-plan` 提供托管区域内容，引擎负责校验、备份与原子写入；自定义 agent 文档路径只在已存在时同步。

> 文档更新只改写 Cambium 自己标记的区域，**其余内容逐字节保留**；写入前自动备份。

配套客户端（菜单栏常驻 + 管理面板 + **AI 层**）见 [Canopy](https://github.com/asdshuaishuai/deepDolphin) 仓库。

## 命名：Sylva · Cambium · Canopy · Dendro

整个项目叫 **Sylva**（拉丁语「森林」）：一个 git 仓库像一片森林——分支是树，提交是年轮。
四个名字各管一层：

| 名字 | 是什么 | 在哪 |
|---|---|---|
| **Cambium**（引擎） | 基于 git 历史的本地项目群进度引擎 + 代码事实引擎，命令 `cambium` | 本仓库 |
| **Dendro**（置信度） | 置信度模块：结构性疑点检测、补丁级置信度三层、热力图产物。引擎内的独立包 | 本仓库 `src/dendro/` |
| **Canopy**（客户端） | 跨平台桌面客户端（Compose Multiplatform，全平台唯一客户端） | [Canopy 仓库](https://github.com/asdshuaishuai/deepDolphin) |
| **Sylva**（整体） | 上面三者的合称 | 文档里互相引用时用 |

名字改过两次：deepGit → moonGit（2026-10-03），moonGit → **Cambium** / deepDolphin → **Canopy** /
置信度 → **Dendro** / 整体 → **Sylva**（2026-11-26，品牌升级）。
> GitHub 上两个仓库的库名暂时仍是 `moongit` 与 `deepDolphin`（未改名，链接有效）；要改由维护者在 GitHub 上操作。

### 改名字，不改身份

> 凡是构成既有数据或既有外部契约的字面量一律保持原样——跟着改名会让引擎认不出已托管的区域、另开新区，
> 让所有现存调用脚本一次性失效，或者让已有的库被判过期重建。

| 这轮改了 | 没改（且**不要**顺手改） | 为什么留着 |
|---|---|---|
| CLI 命令 `moongit` → `cambium`（安装留 `moongit`、`deepgit` 两个兼容软链；argv[0] 三个名字都认） | 数据目录 **`~/.deepgit/`** | 用户已积累的进度库与注册表。改名 = 引擎在空目录重来，旧数据变孤儿 |
| 仓颉包 `moongit.*` → `cambium.*` | 文档托管标记 **`<!-- deepgit:begin -->`** | 已写进用户手写 README/AGENTS 的字面量。改了引擎会**另起新区** |
| 显示名 moonGit → Cambium | 环境变量 **`DEEPGIT_HOME` / `DEEPGIT_BIN` / …** | 外部调用方的既有接口（客户端、CI、shell profile） |
| 置信度命令 `confidence …`、`graph confidence|patchconf` → **`dendro …`**（旧写法保留为别名） | MCP 资源 URI **`deepgit://project/{id}`** | 已发布的协议标识符 |
| MCP 工具 `confidence_*`、`codegraph_patch_*` → **`dendro_*`**（旧名带 `deprecated` / `replacedBy`） | JSON schema 串 **`moongit-patch-confidence/1`** | 已落盘产物与客户端按它识别 |
| 嵌入声明 `window.MOONGIT_EMBED` → **`window.CAMBIUM_EMBED`**（产物两个名字都读） | 库的 generator 值 **`moongit graph db v2`** 等 | 写进已有库的 meta，引擎按它判库新旧 |
| 产物驱动入口 `window.CambiumCodeGraph` / `CambiumArch`（旧名 `Moongit*` 保留为别名） | 场景契约名 **`moongit-graph-scene v1`** | 外部 Canvas2D 移植端按它驱动 |
| | JSON 键名里的 `confidence`（节点字段、回执键 `staleConfidence` 等）、旗标 `--confidence` | 数据键与功能词，不是品牌 |

### 命令对照

| 旧 | 新（正名） | 说明 |
|---|---|---|
| `moongit <任意命令>` | `cambium <任意命令>` | 启动器与 `moongit` 软链都可用 |
| `moongit confidence gen <项目>` | `cambium dendro gen <项目>` | 现算并落盘快照；旧写法仍是别名 |
| `moongit confidence query <项目>` | `cambium dendro query <项目>` | 只读快照 |
| `moongit confidence db <项目>` | `cambium dendro db <项目>` | 单文件 SQLite |
| `moongit graph confidence <项目> [--no-ast] [--llm]` | `cambium dendro check <项目> …` | **现算报告、不落盘**（与 `query` 不是一回事） |
| `moongit graph patchconf <项目> --patch <diff>` | `cambium dendro patch <项目> --patch <diff>` | 补丁置信度 Layer 1 |
| `moongit graph patchconf --merge a.json b.json` | `cambium dendro merge a.json b.json` | Layer 3 合并 |
| `render index <项目> --confidence` | 不变 | 旗标是功能词 |
| MCP `confidence_gen` / `confidence_query` | `dendro_gen` / `dendro_query` | 旧名带 `deprecated` + `replacedBy` |
| MCP `codegraph_patch_confidence` / `codegraph_patch_merge` | `dendro_patch_confidence` / `dendro_patch_merge` | 同上 |

### Dendro：引擎内的独立置信度包

置信度从图谱包里剥离成了独立包 `src/dendro/`（仓颉包 `cambium.dendro`），与引擎同仓、同一个 cjpm 模块——
不是独立仓库。分层是单向的：`util ← graph ← dendro ← kernel / flow / cli`。

- **在 Dendro 里**：疑点检测（`confidence*.cj`）、补丁级置信度（`patchconf*.cj`）、置信度库（`db.cj`）、
  热力图产物（`treehtml.cj`）、文本出口（`rendertext.cj`）。
- **Dendro 只引入** `std`、`cambium.util`、`cambium.graph`；图谱层与工具层**不认识** Dendro
  （引入就是循环依赖，cjpm 直接拒绝）。这两条由 `src/dendro/layering_test.cj` 钉住。
- 为什么不做成 cjpm 的子模块：置信度直接读图谱模型与词法工具，而子模块不能引用引擎模块里的任何东西——
  要做成子模块，得先把工具包和词法层整个下沉成第三个共享模块（还得再起一个名字）。品牌升级不该顺手做大手术。

> ⚠️ **拉到这版改动后要做一次干净构建**：`cjpm clean`（或删掉 `target/` 与 `.build/`）。
> cjpm 1.0.5 把解析过的包依赖缓存在构建状态里，**新增子包目录后不会失效**——实测增量构建时链接行里
> 缺 `-lcambium.dendro`，cli 对 Dendro 的引用全部 undefined；干净构建后依赖树与链接行才是对的。

## AI 架构（deepDesign 模式）

引擎是 **AI 无关** 的确定性内核：不含任何 LLM 调用，也不持有 AI 配置。
它为上层 agent **提供所需的一切**：

| 提供 | 接口 | 说明 |
|---|---|---|
| **上下文包** | `cambium context [项目] [--budget N] --json`（MCP：context 类工具） | 预算内（字符数）的 markdown 事实摘要：总览/脉搏/分支表/日志/里程碑 |
| **工具清单** | `cambium tools --json`（MCP：`tools/list`） | agent 可执行操作的结构化清单（CLI 侧 18 项 / MCP 侧 23 项：读上下文/文档/日志，跑更新，git 操作，里程碑，代码图谱） |
| **工具执行** | 对应的 CLI 子命令 | agent 决定调用，引擎照常执行并返回结果 |
| **代码图谱** | `cambium graph <overview\|tree\|symbol\|impact\|arch\|confidence>`（MCP：`codegraph_*` 六工具） | 符号索引 / 关系树 / 影响面 / 技术架构图 / 代码置信度（详见下节） |
| **委托式审查事实** | `cambium dendro delegate preview\|rule` | 透传 OpenCodeReview 标准 delegate 协议：可审查文件清单、规则解析；**不调用 LLM**，review/scan 被拒绝（详见下文） |

## CodeGraph — 代码图谱与架构图（AI 原生能力）

agent 理解一个陌生仓库，靠的不是把几十个文件全 cat 一遍，而是一张**结构化的图**。
`graph` 命令族把仓库变成可查询的事实：符号索引、依赖关系树、改动影响面、技术架构图。

```sh
cambium graph <项目>                        # 概览：文件/符号/引用边统计（--json 同构）
cambium graph tree <项目> --depth 3         # 关系树：目录 → 文件 → 符号（--json 出全量图）
cambium graph symbol <项目> <符号>          # 符号定位：定义处 + 词法引用文件
cambium graph impact <项目> <符号>          # 影响面：改这个符号会波及谁
cambium graph arch <项目> --format html --out arch.html
                                            # 技术架构图（Canvas 交互图，见下）
# arch 另有 mermaid / dot / json 三种 agent 友好出口
```

**技术架构图**：目录聚合为模块 + 依赖边 + 按语义分层（基础/核心/编排/接口），
`--format html` 产出**零依赖单文件 Canvas 交互图**——布局由引擎确定性计算
（同一仓库两次导出逐字节一致），拖拽平移、滚轮缩放、点选模块看出向/入向依赖、
分层过滤、搜索定位、明暗主题。参考了 pyreverse / dependency-cruiser 的模块依赖聚合
与 archify 的可交互形态，但布局算法与渲染器均为引擎自研。

**如实标注的边界**：符号与影响面是**词法级、文件级粒度**（标识符命中），不是语义调用图；
分层判定是模块名启发式。图里的**边**是事实，**层**是解读——两者在数据中分开存放。

### 代码置信度 `dendro check`（被动能力；Dendro）

AI 生成的代码最常见的不是「编译不过」，而是一批**看起来对**的结构性疑点：定义了没人引用的
符号、空实现、吞掉错误的 catch、魔法数字、深嵌套、复制粘贴的重复函数体、TODO 残留。
`cambium dendro check` 把它们做成**确定性事实**——逐条给出 `file:line` 证据，不替人下结论。

```sh
cambium dendro check <项目>            # 文本报告（现算、不落盘）：分数 + 分类计数 + 明细
cambium dendro check <项目> --json     # 机读：findings / byKind / score
cambium dendro check <项目> --llm      # 预填 LLM 复核提示词（要求逐条裁决并引用代码原文）
cambium dendro check <项目> --no-ast   # 跳过语法树，纯词法
```

- **语法树来自外部开源 `ast-grep`（tree-sitter 内核）**，引擎不自研 parser；未安装时**优雅降级**
  为词法级，并在 `astNote` 里**如实披露**（区分「未安装」与「本次文件的语言都没有语法覆盖」）。
  查找顺序：环境变量 `CAMBIUM_AST_GREP` → `PATH` 上的 `ast-grep` → 用户目录常见位置（`~/.local/bin`、
  `~/.cargo/bin`、`~/.npm-global/bin`）→ 系统级固定路径——`npm install -g @ast-grep/cli` 或
  `cargo install ast-grep` 装进用户目录即可，不需要 root。规则里的节点种类在运行时**逐个拿 ast-grep
  本人验证**（单种类规则 + 空输入，退出码 0 才算认），不认的剔除并写进 `astNote`（节点名随内置的
  tree-sitter 语法版本变：Swift 的 `struct_declaration` / `enum_declaration` 在 0.51 上已并入
  `class_declaration`，混进规则会让**整份规则被拒、这一语言的语法树信号全丢**）。签名里混着别的语句的
  函数节点（tree-sitter 错误恢复的产物，通常是缺分号的宏）直接丢弃，丢弃了几条同样披露。
  覆盖面另有结构化的 `coverage`（见下）。
- **仓颉暂无 tree-sitter 语法包**，因此词法路径被做厚到能产出**长度 / 嵌套 / 魔法数 / 空体**
  四种函数级信号——引擎对自己的代码也能给出有意义的置信度（吞错与重复体依赖 AST 节点边界，词法路径不产出）。
- **孤儿符号是符号级判定**，使用证据是两路的并集：名字在某处（含同文件）以**非声明位置**出现过，
  或有解析后的调用点连到它（与代码索引的 `sites` 表同一批行）。只有声明没有体、而另有同名定义的
  （头文件原型 / 接口签名）不单独报。测试入口（`@Test` / `__lint*`）、入口文件（文件名里的**词**是
  main / app / index / mod / lib / package）与测试文件（词 test / spec / demo / example…，或路径里有
  test / tests / jvmTest / __tests__ 段）已豁免。**框架入口不报**：声明行（或它的声明孪生）带
  `override` / `virtual` / `Q_INVOKABLE` / `Q_SLOT`、上一行是回调注解（`@Override` / `@objc` / `@OnClick`…）、
  C++ 的声明在 `signals:` / `slots:` 段里、运算符重载、Python 的双下划线方法与 `do_*` / `log_*`、
  Qt 的 `*Event` 成员、C/C++ 的非限定枚举（有枚举项在别处被用到）——这些由框架 / 语法 / 解释器调用，
  「全仓没有调用点」对它们不是证据（deepDolphin 列出的 114 条里约 30 条是这一类）。
  ⚠ 「被引用」仍是名字级证据（同名不同物会漏报）。
- **每条疑点带符号键**（`id` / `qual`，键集恒定 10 键）：`id` 与代码索引的稳定 id 同一个键，拿去
  `index query` / `index refs` 能直接回到定义与调用点；`symbol` 是「谁有问题」（幻觉调用的名字）、
  `qual` 是「问题发生在哪」（挂靠符号的限定名）。定位不到符号的（文件级 TODO、构造函数体内）为空串。
- **未解析调用（`unresolved-call`）是提示，不是罪证**：它只是「全仓没有该名字的裸调用」。词法级没有类型与
  依赖信息——探针工程剩余的这一类抽 20 条，**0 条是真的编造 API**。2026-11-27 起按实测精度定权：
  **权重 8 → 3**（与 unused-variable / commented-code 同级），标签改为「未解析调用」。
  报之前先剔掉本文件里已经认识的名字：嵌套的局部函数（含 Kotlin / Python / Swift 的缩进 def / fun）、
  绑定到 lambda 的局部变量与循环变量、`if let x = …`、函数类型的参数与 lambda 参数、枚举项
  （`LOCATING("…")`）、显式 import 进来的名字，以及 `Type name(…)` 这种**对象的构造声明**（调用点提取
  看着像调用）。剩下的在两个仓上抽样：引擎仓 12 条 0 条查实；deepDolphin 136 条里 1 条查实
  （`macos/scripts/render-harness` 还在用已删除的 `CodeGraphVM`），其余全是库 / 框架 / 标准库调用。
  agent 转述前先 `index grep` 或查依赖里有没有这个名字，不要直接说成「AI 编造了 API」。
  带接收者的未解析调用（`obj->m(`）不入这一类，只留在调用点表里。
- **分数按全部检出的疑点算，上限只管「列不列出」**：`findings` 最多列 400 条（每文件每类最多 6 条），
  但分数、`byKind`、`penaltyByFile`、`dimensions` 吃的是全部检出的条目——原先在截断之后求和，
  一个文件里第 7 条孤儿起不罚分、超过 400 条之后仓库越大分越稳。每个 JSON 出口恒发
  `findingsTotal`（一共检出多少条）与 `penaltyTotal`（总罚分）；`astNote` 里写明「罚分已计入总分」。
  读旧快照时这两个键缺失给 `-1`（未知），不回落成 0。
- **`coverage` 是覆盖面的结构化版**（`confidenceJson`、内嵌 / 快照形态、`dendro query` 总览都有）：
  `astFiles` / `lexicalFiles`（走语法树与降级为词法的文件数）、`astBatchesTotal` / `astBatchesFailed`、
  `kindsDropped`（本版 ast-grep 不认、已剔除的节点种类）、`nodesDropped`（丢弃的假函数节点）、
  `kindsUnavailable`（在降级文件上整类缺失的 7 类：`swallowed-error`、`duplicate-body`、`unused-variable`、
  `empty-type`、`god-class`、`lock-imbalance`、`lock-unknown-call`）。降级说明里逐类列全，不再只提两类。
- **几个口径（2026-11-27 准确性批）**：「占位实现」只看函数节点——表达式体 `fun f(x) = expr`、
  无体的接口方法、带成员初始化列表的构造函数、`= default` 都不是占位；空 catch 只报 `swallowed-error`。
  语义层的函数体 = 索引记录的 `line..endLine`（无体声明不参与）；圈复杂度按**词**数（`if(` 认、
  `verify ` 不认）；参数只数顶层逗号，函数类型的参数不算 Bool 标志；不可达代码看花括号深度 + 缩进；
  「深嵌套」只数 if / for / while / try 等控制语句打开的花括号（SwiftUI / Compose 的布局容器、
  lambda、字面量不计，函数体算第 1 层）；`near-duplicate` 与 `duplicate-body` 是同一件事，语法树可用时
  只报后者；`lock-imbalance` 认同一行的 `lock(); defer { unlock() }`，RAII 锁（Rust、C++ 的 lock_guard）
  不判；`pointer-risk` 的 `return &x` 只有 x 被证得是本函数的局部变量才报。
  逐条取舍与实测见 `docs/dendro-confidence-assessment.md` §6 与 `AGENTS.md` 不变量 160。
- **嵌在客户端页面里的图谱产物跟着窗口走**（2026-11-27，用户：「右侧的 tab 太大占位，需要让整张图和窗口
  大小进行动态调整」）。图谱页右侧的「置信度分析报告」面板原先定宽 340px、再窄也占 280px：
  现在宽度跟视口走（1440 以下 304、1120 以下 272），随时可收起让画布占满（面板头的「›」/ 命令条右端的「‹」，
  手动开合记进 localStorage）；视口窄于 860px（≈ 客户端窗口 1090 以下）它不再占一列，默认收起、点节点或按钮时
  从右边滑出盖在画布上；点节点即展开，取消选中（抽屉模式）即收起。画布上的操作提示停 7 秒后淡出。
  项目级疑点数取引擎的全量（`findingsTotal`），与分数同一个口径；截断的披露只留引擎带确切数字的那一句。
  架构图：卡内文字按卡片的实际缩放排（原先定死的像素行位，视图缩小后三行字叠在一起、副行被横向压成一条线），
  放不下就逐行让位，卡片矮于 44px 只留模块名；泳道标签用宿主给的文字级颜色（`canvas.textCols`）；
  视口窄于 1180px 时命令条收成一行（规模注记让位、搜索框收成图标、治理信号一行可横滚）。
- **架构图是快照，图谱与置信度跟着代码走**（2026-11-28，用户定）。`render arch` / `arch query`
  不再随源码变动自愈重建：打开页面看到的是上一次生成的图，回执恒发 `stale`（代码变了、还没手动
  重建 = true）并在文本里给出重建命令；重建入口 = `render arch --force` / `arch update` / 客户端
  「刷新」（force 连载荷一起重算）。代码图谱保持探针自愈（打开页面即随变动重构）、热力图快照过期
  由客户端补生成、置信度页每次现算。详见 `AGENTS.md` 不变量 163。
- **架构图嵌在页面里铺开**（2026-11-27，用户：「架构图很都堆叠在一起了，可以再分散一些」）。嵌入时泳道原先按
  定稿宽度居中一列（大窗口下 1446px 的画布只占 625px），卡片贴着标签列，连线从卡片侧面中点进出、大半压在卡片后面。
  现在泳道横向铺到可用宽度（纵向是瓶颈时铺开，最宽到卡槽名义宽的 1.6 倍），卡片在泳道里对称分布
  （偶数张时正中留出连线的水道），连线从卡片底边出、顶边入，跨行时沿卡片之间的空档绕行；架构级与职责视图同一套，
  独立打开的画面不变。嵌入专用的间距是 `ARCH_EMB_*` 四个常量，经 `archJson` 的 `geo.emb*` 交给驱动；
  旧引擎写的 `arch.json`（`geo` 没带这四个键）在 `render arch` 时自愈重建一次。同批修掉职责泳道框与卡片错位
  （空角色也占行）。详见 `AGENTS.md` 不变量 162。
  同批第二轮：职责视图的角色色改读宿主调色板（`canvas.roleCols` / `roleTextCols`，令牌派生），角色名用文字级——
  原先浅色皮肤下标签只有 1.44–2.20:1；没有宿主值的宿主与独立打开照旧用自带色板。
- **职责视图台阶式排列**（2026-11-28，用户实拍指出连线堆积）。单卡行原先全部居中在同一根轴上，
  每条跨行线挤在同一条走廊、双向两条线完全重合。现在单卡行按行序依次右移（台阶式），走廊落点按端点对散开；
  架构级保持对称铺开。线路再分两侧：自上而下的边贴右缘、自下而上的边贴左缘（台阶右移后两股流向
  各自有空间）。详见 `AGENTS.md` 不变量 162。
  模板版本 `RENDER_TEMPLATE` 5——旧产物读回 4 就重画一次。
- **`render index --confidence` 会校验快照是否过期**：置信度快照依据的索引版本与当前不一致时
  不叠加旧快照（回执如实写「置信度快照过期……先 cambium dendro gen」，`--json` 恒发
  `staleConfidence`）；页面上每个符号给出**定位串** `相对路径:行:列`（一键复制）与「复制符号 ID」。
  产物里不内嵌本机绝对路径。
- **分数按「每文件疑点密度」归一（与仓库规模无关）**：`100·S/(S+密度)`，S=20；
  它是结构性疑点汇总，**不是正确性证明**，这个语义写进每一次输出。
- **`--llm` 只产出提示词，不调用模型**：引擎 AI 无关是红线，语义复核由上层 agent 执行。
- 输出**确定性**：同一仓库两次运行逐字节一致（全序排序 + 排序化迭代），agent 可以对账。

### 为什么这是「仓颉 AI 原生」的示范位

这一模块是仓颉语言特性直接变成产品能力的地方：

- **enum ADT + 穷尽 match 建模语义轴**：`SymKind`（函数/类/结构体/接口/枚举/扩展/别名）
  是提取规则、树渲染、JSON 序列化、影响面分析四方共享的类型。新增一种符号忘了配渲染，
  是**编译期**错误而不是线上脏数据——静态类型把「确定性事实」做进了语言。
- **零正则的手写词法**：仓颉标准库不给正则，这里用字节级 tokenizer + 关键词规则表替代。
  对标识符提取与正则等价，且每条规则可独立单测；多字节 UTF-8（中文注释）在字节层
  天然不是标识符字符，词法边界天然正确。
- **无第三方依赖的图谱**：遍历、建图、布局、Canvas 渲染全部标准库完成——
  引擎保持「git 之外零依赖」的发布形态，agent 宿主不必拖一棵依赖树。
- **确定性输出**：目录遍历排序、插入排序、固定布局算法，同一仓库两次构建逐字节一致——
  agent 可以对账，这是给 LLM 消费的事实该有的性质。

## AI Agent 接入：CLI / MCP / Skill（三件套）

引擎对 agent 的一等公民接口，三者同源（同一套事实与动作，AI 无关）：

### 1. CLI（一次性问答与脚本）

```sh
cambium status --json            # 全部项目状态
cambium context [项目] [--budget N]   # agent 上下文包（markdown，字符预算内）
cambium tools                    # agent 工具清单（JSON）
cambium dashboard --json         # 项目群聚合
cambium index gen myapp          # 建代码索引（成员级；每个项目一次，之后 index update 增量）
cambium index search parse myapp # 按名字搜符号 → index query / outline / refs / impact / grep
```

### 2. MCP 服务器（工具化接入，推荐）

```sh
cambium mcp                      # stdio JSON-RPC（2024-11-05）
```

宿主配置示例（Claude Code / 任何 MCP 宿主）：

```json
{"mcpServers": {"cambium": {"command": "/path/to/cambium", "args": ["mcp"]}}}
```

提供 **43 个工具**（33 个现行 + 10 个旧名别名；别名在 `tools/list` 里带 `deprecated: true` 与 `replacedBy`）：
- 项目管理：`list_projects`、`add_project`
- 上下文与状态：`get_group_context`、`get_project_context`、`get_project_status`、`get_dashboard`、`get_velocity`、`get_project_docs`、`get_journal`
- 更新与追踪：`run_shallow_update`、`run_deep_update`、`run_track`
- git 与里程碑：`git_op`、`list_milestones`、`milestone_add`、`milestone_action`
- 代码索引（agent 定位代码）：`index_gen`、`index_update`、`index_overview`、`index_search`、`index_query`、`index_outline`、`index_refs`、`index_impact`、`index_grep`
- 架构与置信度：`arch_gen`、`arch_update`、`arch_query`、`dendro_gen`、`dendro_query`、`render`
- 补丁级置信度三层（Layer 1 算法信号 / Layer 2 agent 复核走 skill / Layer 3 合并）：
  `dendro_patch_confidence`（Layer 1）、`dendro_patch_merge`（Layer 3）
- 旧名别名（将移除，勿在新方案里使用）：`codegraph_overview`、`codegraph_tree`、`codegraph_symbol`、`codegraph_impact`、`codegraph_arch`、
  `codegraph_confidence`、`confidence_gen`、`confidence_query`、`codegraph_patch_confidence`、`codegraph_patch_merge`

`index_*` 工具同时返回 `content[0].text`（人读摘要）与 `structuredContent`（与 CLI `--json` 同形的对象）；
只读工具带 `annotations.readOnlyHint`，结构化工具带 `outputSchema`。另有 resources（deepgit://project/{id}）与 prompts（project_brief）。
> MCP 工具表是唯一注册表；CLI 的 `cambium tools --json` 从它投影，并额外保留 4 个历史 CLI 兼容名
> （`get_milestones` / `git_commit` / `git_pull_push` / `milestone_done`），因此 manifest 为 47 项。
> `cambium agent capabilities --json` 只返回 33 个现行工具，并把 10 个别名单独放进 `deprecatedAliases`；
> 别名仍可调用，但默认发现不再推荐。

### 3. Skill（教学包，让编码类 agent 学会用引擎）

```sh
cambium skill print              # 输出 SKILL.md 内容
cambium skill graph             # 输出完整图谱生成 playbook
cambium skill graph --target codegraph --confidence-evaluation off  # 基础代码图谱（index-only）
cambium skill graph --target codegraph --confidence-evaluation on   # 代码图谱 + 置信度/OCR/补丁评估包
cambium skill graph --target architecture                           # 独立架构图
cambium agent capabilities       # 客户端/外部 agent 的运行时能力探测（JSON）
cambium skill install            # 安装到 ~/.zcode/skills/cambium/SKILL.md（--dir 可指定）
```

内容含：两种接入方式（标题里的数字由列表长度派生）、工具清单（**从 `mcpToolList()` 生成**，名字与计数
不手抄——对账测试 `testSkillMarkdownToolListMatchesMcpToolList` 双向钉住）、用索引前要先读的五条、
典型任务配方（项目现状 / 项目群周报 / 收尾打扫 / 项目说明 / **代码在哪** / **改这个函数影响谁** /
**这段代码可信吗** / 提交前补丁体检三层 / 架构图）、红线、旧名别名对照。frontmatter 带引擎 `version`。
配方行不教旧名别名（`testSkillRecipesDoNotTeachDeprecatedAliases`）。

### 委托式代码审查（OpenCodeReview sidecar）

`cambium dendro delegate preview|rule` 是 **OpenCodeReview 标准 delegate 协议的薄适配**——
文件筛选、排除规则、规则解析全部沿用上游，不重实现。固定只走 delegate 模式：
**不调用 LLM、不读 API key**；`review` / `scan` 等其它 OCR 模式明确拒绝。
sidecar 的 stdout / stderr / 退出码原样透传；Cambium 全局 `--json` 在未显式指定
`--format` 时补成 `--format json`，显式 `--format text` 保留。

sidecar 发现顺序（`src/cli/cli.cj` 的 `resolveOcrSidecar`）：

1. `CAMBIUM_OCR_BIN`（显式覆盖；指了但不存在 = 明确报错，**不回退**）
2. 真实引擎二进制同目录的 `opencodereview[.exe]`
3. 同目录隐藏名 `.opencodereview[.exe]`（`scripts/install.sh` 的安装形态）
4. 都没有 → `OCR_SIDECAR_MISSING`（提示重装/重建），**绝不回退 PATH**

**构建期嵌入**：根目录 `build.cj` 的 `post-build` 从固定 commit
（`third_party/open-code-review` = `22cfc246eec3436e19716c3f2af8a3d7a4bbbf38`）用
Go 1.26.11、`CGO_ENABLED=0` 构建 `target/release/bin/opencodereview`，同时复制
Apache-2.0 LICENSE 与两份 NOTICE。`cjpm build --skip-script` 会跳过该钩子，
所以发行脚本会校验 sidecar 与许可证文件，缺失即失败（不会产出「看起来完整」的包）。
sidecar 约 62 MB；它是独立进程，不链接进引擎，内核仍是「Cangjie + 系统 git」的依赖面。

**发行形态**：`install.sh` 装成 `$PREFIX/.opencodereview`（启动器注入绝对
`CAMBIUM_OCR_BIN`）；`package-release.sh` 放 `bin/opencodereview`；
Canopy 的 `package-device.sh` 放 `/opt/canopy/engine/opencodereview`
（同样由启动器注入）。Windows 命名预留 `.exe`，本轮不扩建 Windows 发行链。
发行包必须随附 `opencodereview-LICENSE.txt` 与 `opencodereview-*-NOTICE.txt`。

### 代码索引（agent 快速定位代码）

```sh
cambium index gen <项目>                      # 建索引：codegraph.db（SQLite v2）+ index.json
cambium index update <项目> [--force]         # 探针增量：源没变就跳过，变了重建（版本 +1）
cambium index search <模式> [项目] [--kind K] [--lang L] [--limit N] [--file F]
                                              # 按名字/限定名搜符号（大小写不敏感；名字精确 > 限定名相等
                                              #   > 名字前缀 > 子串 > 子序列），每条带稳定 id 与 score
cambium index query <符号> [项目]              # 符号 = 裸名 | Outer.method | id
cambium index query --file <路径> [项目]        # 同 index file
cambium index file <路径> [项目]               # 文件大纲：符号 + 行范围 + 签名 + 调入/调出文件
cambium index refs <符号> [项目]               # 每一个调用点（file:line:col、接收者、tier、所在函数）
cambium index impact <符号> [项目] [--depth N] # 沿 direct/resolved 边反向传递闭包（谁会跟着坏）
cambium index grep <文本> [项目] [--ignore-case] [--limit N] [--context K] [--glob G]
                                              # 字面文本搜索，不依赖索引
cambium index overview <项目>                  # 计数：符号 / 边 / 调用点 / 未解析 / 各 tier
```

- **符号是成员级的**：`kind / name / qual（Outer.method）/ file / line / endLine / col / sig / visibility /
  declOnly`，9 种语言（`lang` 值：swift、kotlin、java、ts、python、go、rust、cangjie、c——C 与 C++ 共用 `c`）。
  入表的成员是函数与类型（`func` / `class` / `struct` / `interface` / `enum` / `extension` / `typealias`）；
  属性 / 字段目前不作为独立符号入表。
  只有声明没有体的（头文件原型、接口方法签名）以 `declOnly: true` 入表——agent 要能在头文件里找到声明处；
  同一工程另有同名定义时它作为该定义的 `decls` 呈现，不单独算定义。
- **稳定 id** `f:<相对路径>:<行>:<名字>`：同一份源码两次索引得到同一个 id，可当句柄回传给
  `index query / refs / impact`（同文件同行同名的重复者带 `#n` 后缀）。行号是 id 的一部分——代码挪了行 id 就变（词法级索引给不出跨编辑恒定的身份，
  不编一个看起来恒定实际会漂的哈希）。
- **从声明处一跳到定义**：`index file <头文件>` 的大纲里有原型的 id；拿它去 `index query / refs / impact`，
  回的是**定义**（含调用方与调用点），声明处列在定义的 `decls` 里。只有声明、没有定义的照常回声明本身。
- **裸名有歧义时不替你挑**：`index query` 返回 `ambiguous: true` 与 `perDef`（逐定义的调用方/被调），
  用限定名或 id 收窄。同名不同语言不算同一个符号。
- **调用边带调用点与确信度** `tier`：`direct` = 限定命中（`Type.name(` / `self.name(`）；
  `resolved` = 裸名在候选里唯一（同文件 → 全工程 → 同模块）；`guessed` = 有歧义、全部连边。
  **全部是词法级候选，不是编译器闭包**——向用户转述必须带这个限定。
- **未解析的调用点**（`dst = 0`）绝大多数是框架/标准库调用（探针工程上约 60%：`Text`、`addWidget`、`isEmpty`…），
  不要说成「项目里没有定义」。各语言关键字与标准库内建在解析阶段丢弃（仅当工程内无同名符号时）。
- **SQL 直查**（给要自己写查询的 agent）：`codegraph.db`
  `nodes(id, kind, name, file, line, lang, findings, max_weight, sid, qual, end_line, col, sig, visibility, decl_only)`、
  `sites(src, dst, file, line, col, receiver, tier, name)`、`edges(src, dst, tier, weight)`、`files(path, lang, lines, symbols)`。
  例：`SELECT s.file, s.line, s.col FROM sites s JOIN nodes n ON n.id = s.dst WHERE n.qual = 'AppModel.goRoute'`。
  旧版（v1）库在下次 `index update` / `cambium dendro gen` 时视为过期自动重建。
- 查不到就是查不到：`index query / refs / file` 对不存在的符号/文件报错、非 0 退出、不编结果；
  `search / grep` 无命中返回空数组。

### 图谱交付物工作流：render check · skill graph · 职责视图

图谱交付物的正身是**单文件交互 HTML**（`cambium render index|arch <项目>`），由客户端与用户直接渲染；
给原生画布用的场景 JSON（`graph arch --format scene`）已退役（2026-10-27）。这一组能力随 `dev` 并入（2026-11-27）：

- `cambium render check <arch|index> <项目>`：**只探测产物是否存在，绝不自愈重建**——GUI 面板靠它决定
  「显示打开按钮还是生成按钮」。MCP 形态是 `render(target=check, artifact=arch|index)`。
  agent 工具清单与 MCP schema 的参数对账由 `testToolManifestAndMcpSchemaParamsAgreeOnSharedTools` 钉住
  （manifest 少声明一个参数，模型在客户端环境就永远调不到它）。
- `cambium skill graph`：LLM 驱动图谱生成的 **playbook 独立出口**。`--target` 把两个交付物分开：
  `codegraph` 与 `architecture`；代码图谱再用 `--confidence-evaluation on|off` 决定是否运行
  「置信度 + OCR + 补丁」评估包。基础版只走 index/query/render，增强版才走 Dendro/OCR/patch；
  架构图只走 `arch_*` / `render arch`，不与代码图谱管线交叉。教学包尾部带同一章节：`skillGraphWorkflow` 是唯一出处。
- 架构图新增**职责视图**：文件按文件名职责词归入入口 / 界面 / 服务 / 数据 / 存储 / 支撑，产物带
  `roles` / `roleLanes` / `roleEdges` / `roleViolations`（词法级——转述时要声明）。
- git 面板：`cambium git status` 的条目出口与 `cambium git commit --paths` 的部分暂存提交，回执统一成
  `{op, ok, output, project}` 同壳。
- `scripts/ci-check.sh`：CI 的检查入口（构建 release + 全量测试，串行；自带工具链与隔离数据目录的环境设置）。

### 红线（三件套共有）

- git 操作白名单（pull/push/commit/stash/unstash/fetch），无 reset/clean/force-push；
  白名单内每条都按 AGENTS.md 不变量 166 加固：push 只推当前分支（钉 push.default=simple）、
  commit 身份兜底不覆盖仓库本地配置、选文件提交按字面量匹配且漏不掉、超时按「结果未知」明示、回执脱敏
- 文档写入仅限 Cambium 托管区域；用户内容逐字节保留
- 引擎只提供事实与动作；判断与表达由 agent 完成

上层 AI 实现（Canopy.app 内置「AI 助手」，或未来的独立 agent 层）负责：
**models.dev 目录选型、provider 通道（ai-sdk 风格，原生 tool_calls）**、
prompt 组装、工具调用循环、答案渲染——与 deepDesign 之于 moonviz 的分层完全同构。

---

## 多平台路线

引擎是**唯一的业务核心**，所有 UI 交互层（各平台客户端）只消费它的两种接口：CLI `--json`（客户端主通道，以子进程方式调用）与 MCP（`cambium mcp`，stdio JSON-RPC，AI agent 用）。客户端传输层只在本机进程之间通信（子进程 + 管道/stdio），**不跨网络**；引擎另带一个只绑 `127.0.0.1`、供人直接使用的本地网页控制台 `cambium web`（见「本地网页控制台」，**不是客户端接口**）。

> 「进程内」这个词在本仓库里只指**进程内 FFI**（把引擎编成 dylib 链接进客户端）——
> 那条路在仓颉 1.0.5 上**已决定不做**（见 `AGENTS.md` 不变量 58），
> 不要把它读成「客户端在同一进程里调引擎」。

| 平台 | 状态 | 说明 |
|---|---|---|
| **macOS** (arm64) | ✅ 已验证 | 当前开发平台；macOS 26/27 需极简兼容 SDK（install.sh 自动处理） |
| **Linux** (x86_64 / aarch64) | 🧭 路线内 | 仓颉官方支持 Linux 目标；引擎只用 `std.*` 与系统 `git`，无 macOS 专有依赖 |
| **Windows** (x86_64) | 🧭 路线内 | 仓颉官方支持 Windows 目标；`cjpm.toml` 的 link-option 为 darwin 专属，移植时需按平台调整 |
| **鸿蒙 PC** | 🧭 路线内 | 仓颉是鸿蒙生态一等语言；走仓颉鸿蒙工具链编译，客户端层见 clients 仓库 |

> 引擎**仓颉内核**零第三方库依赖（JSON / SHA-256 / Markdown 渲染全部自研），外部依赖只有系统 `git`——
> 这是多平台移植成本低的关键。发行包另带独立进程的 OCR 委托 sidecar（见「委托式代码审查」），
> 它不链接进引擎，也不改变内核的依赖面；Windows 目标除系统 git 外还需随包携带 `opencodereview.exe`。

## 快速开始

```sh
# 0. 源码构建需要 OCR submodule 与 Go 1.26.11（只装发行包不需要）：
#    git clone --recurse-submodules …（已有克隆：git submodule update --init --recursive）
# 1. 安装仓颉 SDK LTS 1.0.5：https://cangjie-lang.cn/download/1.0.5
# 2. 构建并安装
sh scripts/install.sh        # macOS 自动处理 SDK 兼容问题，装到 ~/.local/bin/cambium

# 3. 注册项目群
cambium scan ~/dev --depth 4

# 4. 看现状 / 浅更新 / 深度更新
cambium status
cambium update
cambium deep --scope readme
```

## 命令一览

```
cambium list                      列出已注册项目及一句话现状
cambium add <路径> [--name N]      注册项目
cambium remove <项目> [--purge]    取消注册
cambium scan [根目录...] [--depth N]
cambium status [项目]              查看进度现状（只读，不写任何文件）
cambium track [项目]               进度快照：只写进度库，不改文档（钩子用）
cambium update [项目] [--docs S]   浅更新：git pull + 进度快照；显式 --docs 才写文档
cambium deep [项目] [--scope S] [--agent-plan F]  深度更新：pull + 同步文档；可带 agent 区域计划
cambium journal [项目] [--branch B]
cambium git <pull|push|commit|stash|unstash|fetch> [项目]
                                  面板级 git 操作（无破坏性命令）--message M 传提交信息
cambium milestone <add|list|done|drop|remove|reopen> [项目] [名称]
                                  里程碑：--tag T（tag 存在即自动达成）--date --desc
cambium dashboard                 跨项目聚合：活跃度 / 里程碑 / 语言分布 / 待合入
cambium velocity [项目…] [--weeks N] [--json]
                                  提交速度（只读）：按 ISO 周 / 自然月、近 28 天逐日、7 / 28 天环比；不传项目 = 整个项目群
cambium report [项目] [--out F]   导出自包含 Markdown 进度报告
cambium hook <install|uninstall|status> [项目]   post-commit + post-merge 钩子
cambium verify [项目]             校验文档完整性（用户内容是否被改动）
cambium graph <overview|tree|symbol|impact|arch|confidence> [项目] [--json]
                                  代码图谱：符号索引 / 关系树 / 影响面 / 架构图 / 代码置信度
cambium index <gen|update|overview|search|query|file|refs|impact|grep> …
                                  代码索引（成员级，稳定 id）：见上文「代码索引」
cambium confidence <gen|query> <项目> [--file F] [--symbol S] [--kind K] [--weight W] [--top N]
                                  置信度快照：gen 生成（索引过期先自愈）；query 只读快照
cambium arch <gen|update|query> <项目> [模块] [--violations]
                                  架构索引：模块聚合 + 分层判定 + 泳道布局
cambium render <arch|index> <项目> [--confidence] [--force]
                                  用持久化 payload 渲染单文件交互 HTML（未变即复用）
cambium tools / cambium mcp / cambium skill <print|install>
                                  agent 三件套：工具清单 / MCP 服务器 / Skill 教学包
cambium web [--port N] [--open]
                                  本地网页控制台（只绑 127.0.0.1，供人使用；--open 打开浏览器）
cambium context [项目] [--budget N]
                                  agent 上下文包
cambium config <list|get|set> [k] [v]
                                  配置键：language / update.backupKeep / update.maxShallowBranches / roots
cambium doctor                    环境自检
cambium version                   引擎版本号
```

全局选项：`--json`（机器可读）、`-q`（静默）、`-v`（详细日志）。

**`<项目>` 怎么写**：精确引用——id、全名、精确路径（相对路径按当前目录解析，末尾斜杠无所谓）——照旧。之后是弱引用，由强到弱：上级目录、
末级目录名、大小写不敏感的全名、名称子串（至少 2 个字符）；**弱引用必须唯一命中**，命中多个是歧义：
`USAGE`（退出码 2）并列出全部候选，不会悄悄取第一个（`cambium remove vtes` 在 vtest / vtest2 并存时一个都不注销）。
路径子串不算引用（路径里的时间戳、版本号与「用户指的是它」无关）。两个项目同名时全名仍是第一个——名字的唯一性
该在注册时保证（`AGENTS.md` 不变量 171）。

## 本地网页控制台（`cambium web`，只给引擎自己用）

引擎自带一个本地网页控制台，供人直接在浏览器里看/操作引擎（**不是客户端接口**：Canopy 等客户端仍只经
CLI `--json` 与 MCP，不依赖它）：

```sh
cambium web              # http://127.0.0.1:7777/（只绑回环；Ctrl+C 停止）
cambium web --port 7778  # 换端口
cambium web --open       # 顺便调用 xdg-open / open 打开默认浏览器
```

页面（HTML / CSS / JS）内嵌在二进制里，离线可用、无外链资源。覆盖：总览（dashboard + 状态 + 里程碑 +
语言分布）、项目（状态 / 里程碑 / 日志 / 文档 / 提交 / 图谱 / 操作）、速度（周柱状图 + 7/28 天环比）。

- **只绑 127.0.0.1**：Host 必须是回环名（挡 DNS rebinding）、无 CORS、POST 校验同源 Origin /
  `Sec-Fetch-Site` 与 `Content-Type: application/json`；没有静态文件路由（页面是内置字符串）。
- 只读接口与 CLI 共用 payload 构造点（`/api/status` = `status --json`、`/api/dashboard`、
  `/api/velocity`、`/api/milestones`、`/api/journal`、`/api/docs`、`/api/git/log`）；
  写操作复用同一批核心函数（`update` / `deep` / `track` / `git` / `milestone` / `render`）。
- 图谱页：`/api/render/check` 探存在性、`/api/render` 触发生成、
  `/api/graph?project=&kind=index|arch` 直接返回产物 HTML（控制台用 iframe 嵌入，也可新窗口打开）。
- 串行处理请求（本地单用户）；长动作（`deep`、`render index`）执行期间其它请求排队。
- 实拍见 [docs/web-console/](docs/web-console/)（headless Chromium 上的真实页面）。
- 边界：它**不是**第三套对外契约（没有 OpenAPI、`/api/*` 没有稳定性承诺，客户端不得依赖）；
  给 agent / 客户端用的能力仍按「CLI 子命令 + MCP 工具 + `tools --json`」同步（不变量 142）。
  HTTP 服务的唯一豁免就是 `src/cli/web.cj` 一个文件（`AGENTS.md` 不变量 58）；`cambium serve` 仍然没有。

## 客户端契约

**没有给客户端用的本地 HTTP API，也没有 `cambium serve`。** 客户端（各平台 UI 层）以**子进程**方式调用 CLI，
读 `status` / `dashboard` / `milestone list` / `journal` / `docs` / `config` 的 `--json` 输出；
写操作调用 `update` / `deep` / `track` / `git <op>` / `add` / `scan` / `milestone <子命令>`。
（引擎自带的 `cambium web` 是只给人用的本地网页控制台，不属于客户端契约面。）

`--json` CLI 与 MCP 工具输出共用同一套结构，**键名即契约**。
其中 `status --json` 恒为 `{projects, summary, language}` envelope——单项目与多项目同形状。

**提交速度**走 `cambium velocity [项目…] --json`（与 MCP `get_velocity` 同一个构造点）：不传项目 = 整个项目群，
每个项目一个对象、键集恒定——`weeks[]`（ISO 周，`key/start/end/commits/partial`）、`months[]`（`key/commits/partial`）、
`perDay[]`（近 28 天，`date/commits/partial`）、`commits7d/prev7d/change7d/trend7d`、`commits28d/prev28d/change28d/trend28d`、
`perWeek/perMonth`（只用完整周期算）、`activeDays28d`、`windowWeeks/windowMonths/windowDays`、`scope`、
`scanned/scanLimit/truncated/outsideWindow`、`error`。**`partial=true` 的桶是还没过完的本周期**，别拿它和完整周期比
（画曲线时要标注或截掉）；**-1 是「读不出来」不是 0**（`ok=false` 时所有数值都是 -1、数组为空、`trend` 为 `unknown`）。
口径：全部 ref 上的提交、按作者本地日历日、合并提交照算（`AGENTS.md` 不变量 170）。

图谱两页走 `render index --confidence` / `render arch`：文本回执给人看（末行 + 产物路径），
`--json` 回执给调用方判状态（`reused` / `updateCount` / `confidence` 四态 / 恒发的 `staleConfidence`）。
**客户端的义务**：`render index` 的回执说「置信度快照过期」时要先 `cambium dendro gen <项目>` 再重绘——
引擎不叠加旧快照，这一页就没有热力图。CMP 客户端在 `renderGraph` 里做了这一步自愈。
`cambium dendro check <项目> --json` 的每条 finding 有 10 个键（`id` / `qual` 可为空串）：镜像要么接住，要么显式豁免。

图谱产物可以**内嵌**进宿主页面（CMP 客户端的两张图谱页就是这么做的）。原样塞进去时，产物自带的
页头、工具条、面包屑、技术状态条会和宿主的外壳叠在一起，配色也不是一套；所以由产物自己适配宿主——
宿主在产物**任何脚本之前**（`<head>` 最前面）声明：

```js
window.CAMBIUM_EMBED = {
  chrome: "page",            // 收拢外壳：一条命令条 + 画布 + 一条通栏底条；不声明 = 独立完整版
  vars:   { "--bg": "#1f1f1f", "--text": "#ffffff", "--cyan": "#60cdff",               // 主题变量
            "--e-ctl-h": "32px", "--e-foot-h": "32px", "--e-r-ctl": "4px", "--e-r-card": "8px" },  // 尺寸契约（可选）
  canvas: { bg: "#1f1f1f", atmosphere: false, radius: 8, red: "#ff99a4", /* … */ }
};
```

- `vars` 是 CSS 自定义属性，产物把它们写进 `<html>` 与 `<body>` 的内联样式。变量名见两份产物各自的
  `:root`（热力图：`--bg / --panel / --line / --line2 / --text / --muted / --muted2 / --green / --yellow /
  --red / --cyan / --radius / --sans / --mono`；架构图：`--bg / --grid / --text / --muted / --panel /
  --border / --accent / --arrow / --chip`），多余的无害。
- `canvas` 是画在 canvas 上的颜色与圆角（CSS 管不到像素）：键名见驱动里 `cv(key, 原值)` 的调用处；
  架构图是它的暗色调色板的键名（`bg0 / bg1 / grid / text / muted / border / arrow / accent / cols / fills / card / mini`）。
- **尺寸契约（可选）**：`--e-ctl-h` 控件高、`--e-foot-h` 底条高、`--e-r-ctl` 控件圆角、`--e-r-card` 卡片圆角——
  让嵌入页的输入框、按钮、卡片与宿主的控件同高同圆角（CMP 传 `ControlHeight` 与 `Radius` 令牌，换皮肤即跟着变）。
  不传就回退到产物自己的定稿值，旧宿主不受影响。
- **布局看视口**：嵌入模式下产物按它拿到的视口排布，而不是把定稿布局整体缩小——
  架构图的泳道按可用区域的宽高比折行（4 个模块在 1040×634 的页面里，从一行 0.77 倍折成 2×2 的 1.35 倍，
  卡片上的字从 6px 到 12px）；热力图按可用区域选列数、色带包住自己的卡片、图例与操作按钮并进通栏底条。
  窗口拖大拖小时，还在「适应画布」状态就重新取景；用户手动缩放/平移过的不抢。独立打开时沿用定稿布局，一个像素不变。
- 宿主**不要**覆写产物内部的类名与结构（`AGENTS.md` 不变量 155、156）：适配由产物负责，老引擎的产物
  不认识这份声明，按独立版渲染，不会坏。
- `arch.json` 带 `geo`（槽位几何，折行只认这一份）才是当前数据形状：更早的构建写出的没有它，
  `render arch` / `arch query` / MCP 遇到会按过期**自愈重建一次**（与索引的 `payload_shape` 同一纪律——
  探针一致 ≠ 数据形状一致），版本号 +1。
- 产物的复用判定比对**模板版本**（注释行 `<!-- cambium render · template=N -->`）：引擎升级后模板变了，
  输入没变的旧产物也会重画一次，不会一直复用旧外壳。

## 它怎么判断「进度」

| 状态 | 判定 |
|---|---|
| `active` | 3 天内有过提交 |
| `idle` | 14 天内 |
| `stale` | 超过 14 天未提交 |
| `merged` | 已是默认分支的祖先 |

每个项目还输出**工程脉搏**：提交类型构成（Conventional Commits 分类）、热点文件、
未跟踪文件 / stash / 多工作区提醒、当前分支的合入建议（fast-forward / 三方合并 / 已合入）。

## 设计取舍（重要）

1. **进度状态存全局库（`~/.deepgit/store/<项目>/`），不写进项目工作区。**
   天然跨分支安全，不污染 git status。项目内只写托管的文档区域与（可选）git 钩子。
2. **只改写自己标记的区域。** 用户手写内容逐字节保留；`overview` / `architecture` / `commands` / `history` 同理。
3. **内容未变则保留原时间戳**，避免文件抖动与提交噪音。
4. **客户端可驱动的 git 操作是白名单制**：pull（--ff-only）/ push / commit / stash / unstash / fetch，
   刻意不提供 reset/clean/force-push。
5. **非 git 目录降级但不放弃**：用文件 mtime 追踪并明确标注「非 git 模式」。
6. **仓颉内核零第三方库依赖**：外部依赖只有系统 `git`。
   （⚠️ 这里原来写着「git 与 curl（AI 调用走 curl）」——AI 层移到客户端后
   `grep -rn curl src/` 零调用点，`doctor` 只检查 git。
   **残留的依赖声明比没有声明更糟**：它让用户去装一个根本没人用的二进制。）
   发行包随附的 OpenCodeReview sidecar 是**独立进程**（构建期从固定 submodule 编译），
   只在 `dendro delegate` 下调用，不进入引擎依赖图、不参与默认命令。

## 叙述生成

浅/深更新的摘要与章节由内置**规则引擎**（确定性启发式：提交前缀分类、分支名归类）生成，
不依赖任何 LLM。要 AI 增强？在上层客户端里问 AI 助手，或让它驱动引擎工具——引擎只提供事实与动作。

## 项目结构

```
src/util/     JSON / SHA256 / 文本 / 时间 / 路径 / 进程 / 日志 / 错误（叶子，仅依赖 std）
src/kernel/   配置 / 注册表 / 存储 / git 封装 / 事实采集 / 里程碑 / 进度 / 叙事 / 文档区域 / 渲染 / 钩子
src/graph/    CodeGraph：符号索引 / 关系边 / 影响面 / 架构图（只依赖 util）
src/dendro/   Dendro：代码置信度 / 补丁置信度 / 热力图产物（只依赖 util 与 graph）
src/flow/     浅更新 / 深更新 / 状态聚合 / 仪表盘 / 报告 / agent 上下文（编排层）
src/cli/      命令分发 + MCP 服务器（stdio JSON-RPC）
scripts/      install.sh / cambium.sh / build-minimal-sdk.sh / package-release.sh /
             nc-graph-confidence.sh / nc-audit-2026-10-09.sh（负控：注入真缺陷→判据必须变红）
build.cj      构建钩子：post-build 编译并自检 OCR 委托 sidecar、复制许可证/NOTICE
third_party/  open-code-review submodule（固定 commit，Apache-2.0；只用于 delegate sidecar）
```

依赖方向严格单向：`util → kernel → flow → cli`；`graph` 只依赖 `util`，与 `kernel` 并列供 `flow`/`cli` 消费。

## 构建细节与已知边界

见 [AGENTS.md](AGENTS.md)（仓颉编码约定、macOS SDK 兼容；测试基线以 `cjpm test` 实跑为准，
当前 837 项——Linux 上全绿；曾经的环境性红见下）。

- SHA-256 自研（通过官方测试向量），不用于密码学安全场景。
- AI 摘要质量取决于提交信息质量。
- **面板级 git 操作的边界**（2026-12-30 审查强化，细则见 AGENTS.md 不变量 166）：白名单不变；
  pull/push/fetch 预算 300s、本地操作 120s，**客户端调用超时须 ≥ 引擎预算 + 2s**（否则用户只看到
  客户端那句笼统的超时）；超时 = 结果未知，回执会明示、不要盲目重试；文件名含英文逗号的文件
  无法经 CLI `--paths a,b` 单独勾选（会明确报错而不是静默漏掉），全量提交不受影响；
  没配 git 身份时仍用占位身份 `deepgit <deepgit@local>` 提交，但回执会披露。
- **测试基线**：`cjpm test --parallel 1` 共 851 项（graph 82 / kernel 288 / flow 103 / util 115 / cli 146 / dendro 117）。
  Linux 上 `/bin/sh` 是 dash 时两条「超时必须真杀进程」的用例需要 bash（`exec -a` 是 bash 扩展），
  夹具已改为自动挑 `/bin/bash`（Linux 环境性红由 3 条降到 1 条，剩 `chflags` 那条）；`scripts/ci-check.sh` 两种工具链布局（macOS `current/envsetup.sh`、
  Linux `current/cangjie/envsetup.sh`）都认。
- **代码置信度的边界**：孤儿是**词法级保守**判定（名字从未在非声明处出现），测试入口
  （`@Test` / `__lint*`）与入口文件已豁免；**不追**传递性死代码；语法树信号只对
  ast-grep 覆盖的语言启用（仓颉走词法近似）。**分数已按规模归一**，但低权重疑点
  （魔法数等）数量仍会压分，请以 `byKind` 分类明细为准，不要只看 headline 分数。
  孤儿报告的处置口径：未使用的**私有**符号可安全删除（文件外不可能有人引用）；
  **公开**符号可能是预留给后续能力的 API，引擎只报告、不自动删除。
- **代码索引的边界**（v0.3.0 的取舍，数字取自探针工程 /tmp/itest：9 种语言、2.3k 符号）：
  · **稳定 id 是名字基的** `f:<相对路径>:<行>:<名字>`——同一份源码两次索引得到同一个 id，
    但代码挪了行 id 就变。词法级索引给不出跨编辑恒定的身份，这里**不编一个看起来恒定、
    实际会漂的哈希**；要跨编辑追踪请用 `qual` + 名字自己兜。
  · **v1 库视为过期**：旧版 `codegraph.db` 在下次 `index update` / `cambium dendro gen` 时自动重建，
    不做迁移（schema v2 的列是新增的，旧库没有可迁的数据）。
  · **调用边是词法级候选，不是编译器闭包**。tier 的含义见上文「代码索引」；探针上调用点
    18131 个、未解析 10911 个（约 60%），未解析的绝大多数是框架/标准库调用
    （`Text` ×667、`addWidget` ×354、`isEmpty` ×309…）——**不要说成「项目里没有定义」**。
    接收者调用（`a.b(`）在接收者类型未知时按裸名解析：探针上 1508 条 `resolved` 边里有 815 条
    的证据来自带接收者的调用（接收者的类型未知）——**可能误连**，向用户转述必须带这个限定。
    显式接收者（不是 self / this）的同名调用**不连回所在函数自身**（`m_autoTimer->stop()` 写在
    `AppModel::stop` 里记为未解析，不再产生假自环）；同名**重载之间**的委托调用
    （`summary(a, b, c)` 写在另一个 `summary` 重载里）在词法上与递归分不开，仍会表现为自环。
  · **没有真正的增量解析**：`index update` 是探针增量（源没变就跳过；变了整库重建，版本 +1）。
  · C++ 栈上构造的对象不计调用点（`Foo f; f.m()` 的 `f.m(` 按裸名 `m` 解析）。
  · 扫描器**一行只记一个符号起点**：同一行上闭合括号之后的声明不记（`}; class B {}`、
    `int f() {…} int g() {…}` 这类写法会丢后一个）；正常排版不受影响。
  · **声明行上的调用不计调用点**：签名、默认实参、装饰器所在行上的调用
    （`fun f(a: Int = helper(1))`、`@cache`）不记，只有函数体里的调用入库。
  · **`->` 只在 C / C++ 里当成员访问**；Kotlin / Java 的 lambda 箭头（`x -> f(x)`）与 Rust / Python /
    Swift 的返回类型箭头不是接收者——箭头后的调用是自由调用。
  · **行中开的块注释不跨行跟踪**（`int x; /**< 说明` 换行续写）：续行在「提及证据」里仍算代码。
  · 嵌套函数与 lambda 不入符号表（里面的调用挂在最外层函数上）；构造函数不入表——构造函数体内的
    疑点没有符号键（探针上 400 条里 9 条）；Qt 的 `emit sig(` 被当成声明；全大写加下划线的名字
    按形状当作宏丢弃（探针上碰巧都对，但依据是长相不是事实）。
  · **「新鲜」也看数据形状**：更早的构建留下的索引（函数节点没有成员级三键）即使源码没变也会被
    自动重建一次——见证是 `codegraph.db` 里 `store_meta` 的 `payload_shape` 行，不去读 index.json
    （解析几 MB 的 JSON 仍要上百毫秒，而 `index query` 每次都要过新鲜度判定；解码本身 2027-01-01 起走
    严格构造的快速路径，不再是大头——`AGENTS.md` 不变量 168）。
  · **卷可达性预检靠起 `stat` 子进程**（挂起的网络卷上进程内 stat 会卡死整个引擎，子进程是唯一能放弃等待的
    隔离手段）：首探 1.2s，超时后放宽到 4.8s 重试一次，两次都超时才判「持续阻塞」并缓存 60 秒
    （2026-12-30 前是一次超时即判不可达并缓存，高负载下可达的卷会显示成「路径不存在」一分钟；
    `AGENTS.md` 不变量 169）。
  · MCP 工具尚未声明 `outputSchema`（形状靠 `structuredContent` 与描述文字约定）；
    两遍词法扫描（成员级扫描器与 `build.cj` 的引用遍）各有一套口径，偶有不一致；
    其余未做项见 [docs/ROADMAP.md](docs/ROADMAP.md)。
  · **macOS 客户端的 AgentCore 尚未接入 5 个新索引查询工具**（`index_query / refs / impact /
    search / grep`）——引擎侧 CLI 与 MCP 都已就绪，客户端侧是后续工作。
  · **MCP 与 `tools --json` 的现行工具名并不对齐**（v0.2 之前的旧账，本轮没并）：两边同名的 23 个，
    MCP 独有 9 个（`add_project` / `list_projects` / `get_project_status` / `get_dashboard` / `run_track` /
    `git_op` / `list_milestones` / `milestone_add` / `milestone_action`），`tools --json` 独有 4 个
    （`get_milestones` / `git_commit` / `git_pull_push` / `milestone_done`——客户端 AgentCore 按这些名字分发）。
    6 个旧名别名两边一致。本轮新增的 `index_*` 九个两边同名同数；并表要动客户端的分发表，另起一轮。
- **Linux 上的环境性红已清零**（曾经 3 条，都是夹具依赖 macOS / bash 的行为，不是功能坏了；
  处置一律是改夹具而不是改断言——`AGENTS.md` 不变量 148）：两条 `/bin/sh` 是 dash 不认 `exec -a` 的
  2026-12-30 改走 bash；`testDocWriteFailureStillPersistsProgressToStore` 2027-01-01 改为在没有 `chflags` 的
  平台锁文档所在目录的写权限（macOS 分支一字未动）。2027-01-01 在 Linux 上实跑 837/837；macOS 上未实跑。
- **`graph arch` 系列的内存**：`--format json | html | scene` 会把整个图谱**加上每个模块的
  文件级下钻**都序列化出来，内存需求随仓库规模上涨。**仓颉运行时的默认堆上限偏小**，
  大仓库会 `OutOfMemoryError` —— 这不是算法问题：用 `cjHeapSize` 提高堆即可
  （**必须带单位**，如 `1gb`；范围 `[4MB, 系统内存]`，不带单位会被静默忽略）。
  `scripts/cambium.sh` 与 `install.sh` 安装出的启动器已默认注入 `cjHeapSize=1gb`
  （**不覆盖**你显式设置的值）；直接跑 `target/release/bin/main`、或客户端内嵌引擎副本时需自行设置。
  发布包（`scripts/package-release.sh` 生成的 `cambium-v*.tar.gz`）根部同样带这个启动器，
  且**自带仓颉 runtime dylib**（`runtime/lib/`）、二进制只保留 `@executable_path` 相对 rpath ——
  解包后 `env -i ./cambium --help` 能跑即为包自包含的判据；产物在本地生成，不入库（见 `.gitignore`）。
  实测：deepGit / deepOrca / ddolphin 的 `--format json | html | scene` 在默认堆下会崩或**时崩时通**，
  `cjHeapSize=1gb` 下三者恒定通过（deepOrca 的最小可用值是 `512mb`）。
  `--format dot | mermaid` 只出模块级依赖，始终轻量。
  `scene` 另有**单视图边数上限**（`SCENE_MAX_EDGES_PER_VIEW`）作为兜底：超限按权重降序保留
  （留最重的依赖），并在每个视图里**恒发** `edgesDropped`（0 = 完整）—— 截断会披露，不会静默；
  常规仓库（≤560 边/视图）`edgesDropped` 全为 0，不受影响。

## 发版（GitHub Releases）

**打 tag 即发版**：`.github/workflows/release.yml` 监听 `v*` tag，**并行**构建
macOS arm64 与 Linux x64 两个平台的 `cambium-<tag>-<平台>.tar.gz`，再由 release job
把两个资产挂到同一条 release 上。资产名带版本号（`cambium-v0.2.0-linux-x64.tar.gz`）。

- **客户端怎么取**：deepin 客户端的引擎下载链（`logic/EngineDownload`）走
  GitHub Releases「最新版本」API，按**平台后缀**挑资产（`linux-x64` / `darwin-arm64`），
  **不认死版本号** ⇒ 发了新 tag，客户端下一次检查就能拿到新引擎。
  mac 侧曾用固定 URL `releases/latest/download/cambium-darwin-arm64.tar.gz`
  （**无版本号**）⇒ 与实际资产名 `cambium-v0.1.0-darwin-arm64.tar.gz` 对不上 ⇒ 404。
  ⇒ **mac 侧要改成和 deepin 同一套「查 API + 按平台挑资产」**（已知待修）。
- **从哪条分支发**：⚠ **从 `dev` 发**（不是 `main`）。`main` 落后 `dev` 49 个提交
  （代码图谱 × 置信度热力图重做 + SQLite 图库/置信度库那批）⇒ 从 `main` 发的包
  **比客户端本机装的还旧**，客户端下载完反而降级。
  ⇒ 判据：**发布出去的引擎必须 ≥ 客户端当前使用的引擎**。
  （本条是 2026-10-20 自行拍板的：发版属「可逆的公开发布」，按协作规约第 2 条
  直接定，不停下来提问；理由与影响面记在这里。）
- **版本号是单一真相源**：`src/util/version.cj` 的 `ENGINE_VERSION` 是代码侧唯一出处；
  `cjpm.toml` 的 `version` 字段没法引用代码常量，由**测试**钉死两处同值
  （改一处忘另一处，测试立刻红）。CLI `version` 输出与 MCP `server.version`
  都取同一个常量。
- **重发同一个 tag**（改了 workflow 想重跑，或某个平台构建挂了）：用
  `workflow_dispatch` **显式填 tag**（如 `v0.2.0`）—— 手动触发时 `github.ref` 是**分支**，
  不显式指定就会 checkout 到分支的代码、还把 release 建在分支上（tag 指向空，
  客户端按 `releases/latest` 取不到）。
- **发版流水线的三个易踩点**（都实测踩过）：
  ① 仓库默认 `GITHUB_TOKEN` 权限可能是 read-only ⇒ 建 release 会被 API 拒 **403**
  ⇒ workflow 显式声明 `permissions: contents: write`；
  ② 产物必须是**自包含**布局（`cambium` 启动器 + `bin/cambium-cli` + `runtime/lib/`），
  验收口径 = `tar xzf <产物> -C /tmp/x && env -i /tmp/x/cambium --help`（`env -i` 是关键）；
  ③ **Linux 打包的依赖探测不能依赖构建环境** —— `ldd` 靠运行时的库搜索路径解析依赖，
  在 CI 的另一个 step（没 `source envsetup.sh`）里全部 `not found` ⇒ 会**静默**产出
  没有仓颉 runtime 的坏包，而流水线照样全绿 ⇒ 现在依赖清单改用 `readelf -d` 的
  `DT_NEEDED`、库来源改用 SDK 目录、找不到就 `exit 1`，且打包后**真的**解包跑一次。
- ⚠ **v0.2.0 的 Linux 资产是坏包**（`runtime/lib/` 是空的，装下来跑不起来；
  mac 资产是好的）—— 已在 **v0.2.1** 修好，用 v0.2.1。

## 分支与开发线（用户 2026-12-30 定：只保留 dev 开发）

- **长期开发线只有 `dev`**。`main` 是默认 / 发版分支，不在上面开发；`gh-pages` 只放站点。
- 2026-12-30 把当时领先 `dev` 40 个提交的主线（`feat/embed-ocr-delegate` + `fix/git-ops-hardening`，
  含 Cambium 品牌、Dendro 委托、`git log --json`、面板级 git 操作强化）**fast-forward 并入 `dev`**
  （无合并提交，`dev` = `fa8eb55`）。
- 随后删除了已全部包含在 `dev` 里的开发分支（本地与 origin 同步删除；要恢复按下面的 SHA 建回即可，
  一个提交都没丢）：
  `feat/conf-join` 62ba635 · `feat/embed-chrome` ae3b48f · `feat/embed-fit` c73cb69 ·
  `feat/embed-ocr-delegate` fa8eb55 · `feat/index-core` fca1230 · `feat/release-020-tool-deprecation` 663b2bc ·
  `feat/skill-docs` 27990d4 · `feat/sylva-brand` 1559885 · `fix/cpp-graph-symbols` 64decd1 ·
  `fix/git-ops-hardening` fa8eb55 · `fix/audit-2026-10-09` 6ad0363 · `graph/confidence-hardening` a45d24b
- 以后的做法：需要隔离时开**短命**分支，合进 `dev` 后即删；不再养长期并行的功能线——
  这次 `dev` 落后主线 40 个提交、两边的 AGENTS.md 各自追加不变量（编号撞车），就是教训。
  跨仓协作先 `git log origin/dev..origin/<分支>` 看清哪条是真主线再动手。
- 下面「项目进度」区域由引擎自动维护，仍可能列出旧分支名；下次浅更新后自然刷新。

<!-- deepgit:begin progress -->
## 项目进度

> 本区域由 **Cambium** 自动维护（浅更新）· 更新于 2026-10-10 17:13
> 追踪 4 个分支 · 2 处未提交改动

### 工程脉搏

- 提交构成：`feat` ×10 · `fix` ×13 · `perf` ×2 · `docs` ×2 · `chore` ×1 · `other` ×2
- 注意：`dev` 可直接 fast-forward 到 `main`

### `dev`（当前）

- **状态**：活跃 · 最近提交 2026-10-10 16:40（`82c21ff2` feat: patchconf entities 补 file/line 字段——客…）
- **摘要**：最近 30 个提交：修复×14、新增×10、文档×2、其他3类×4，（已达 30 条基线上限，此处为样本而非全部提交）
- **近期进展**
  - 新增：“patchconf entities 补 file/line 字段——客户端低置信度…
  - 新增：“AI 出口补齐——MCP codegraph_arch 出 scene 画布契约 + …
  - 修复：“dogfood 实测三连修——引擎对自己的文档不再无能为力”
  - 合并：“审计 47 条发现全链路修复（三轮：修复/复审残留清零/终…
  - 修复：“终审补漏——.c 路径双重扩展名 + 前置声明误入 stub 通道”
  - （另有 25 个提交未展开，见 journal）
- 本次记录 30 个提交 · 领先默认分支 29 个提交

### `main`（默认分支）

- **状态**：活跃 · 最近提交 2026-10-07 22:41（`3152b96f` feat: CLI 外壳层双语（zh/en）—— 数据层早已双语…）
- **摘要**：最近 30 个提交：文档×14、新增×4、修复×4、其他4类×8，（已达 30 条基线上限，此处为样本而非全部提交）
- **近期进展**
  - 新增：“CLI 外壳层双语（zh/en）—— 数据层早已双语，补齐话术层”
  - 文档：“长周期路线图（Phase 1 数据深度 → Phase 2 动作扩展 → …
  - 修复：“skill 内容命名修正 deepgit→cambium（frontmatter/MCP …
  - 文档：“官网 landing page”
  - 文档：“官网 landing page（GitHub Pages）”
  - （另有 25 个提交未展开，见 journal）
- 本次记录 30 个提交

### `fix/audit-2026-10-09`

- **状态**：活跃 · 最近提交 2026-10-10 14:13（`6ad03637` fix: 终审补漏——.c 路径双重扩展名 + 前置声明误入…）
- **摘要**：最近 30 个提交：修复×14、新增×8、文档×5、其他2类×3，（已达 30 条基线上限，此处为样本而非全部提交）
- **近期进展**
  - 修复：“终审补漏——.c 路径双重扩展名 + 前置声明误入 stub 通道”
  - 修复：“清零审计复审残留（M3 重修/L10 收紧/L15 预分配 + 9 条…
  - 文档：“审计复审（针对 74abba5）：35 全修 / 9 部分 / 3 未修…
  - 修复：“修复 audit-2026-10-09 全部 47 条发现（5 high / 26 me…
  - 文档：“引擎全面审查报告归档（47 条发现：5 high / 26 medium …
  - （另有 25 个提交未展开，见 journal）
- **下一步**
  - 推进该分支的收尾与验证，考虑合并回默认分支
- 本次记录 30 个提交 · 领先默认分支 25 个提交

### `graph/confidence-hardening`

- **状态**：活跃 · 最近提交 2026-10-09 03:04（`a45d24bb` fix(graph): 修大仓库 OutOfMemoryError —— 真因是…）
- **摘要**：最近 30 个提交：修复×13、新增×5、文档×5、其他5类×7，（已达 30 条基线上限，此处为样本而非全部提交）
- **近期进展**
  - 修复：“修大仓库 OutOfMemoryError —— 真因是运行期堆上限（cjH…
  - 修复：“scene 出口加单视图边数上限 + 披露（修大仓库 OutOfMem…
  - 性能：“stripCode 零拷贝快路径（与 stripComment 同款）”
  - 构建/依赖：“清理自审判定的死符号（13 个孤儿中移除 4 个无引…
  - 修复：“架构图补上 _ord —— JS 读的字段不在 archJson 的节点形…
  - （另有 25 个提交未展开，见 journal）
- 本次记录 30 个提交 · 领先默认分支 17 个提交
<!-- deepgit:end progress -->
