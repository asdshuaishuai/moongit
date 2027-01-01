// Agent 工具注册表：CLI manifest、MCP tools/list、Skill 与 capabilities 的唯一来源。
// 引擎 AI 无关：这里只声明能力、参数、废弃关系与只读注解，不执行 agent 循环。
package cambium.flow

import std.collection.*
import cambium.util.*

// ------------------------------ 工具清单 ------------------------------

func mcpSchemaObject(properties: Array<(String, String, String)>, required: Array<String>): JsonValue {
    // (name, type, description)
    let props = Json.obj()
    for ((n, t, d) in properties) {
        let p = Json.obj()
        Json.set(p, "type", Json.of(t))
        Json.set(p, "description", Json.of(d))
        Json.set(props, n, p)
    }
    let o = Json.obj()
    Json.set(o, "type", Json.of("object"))
    Json.set(o, "properties", props)
    let req = ArrayList<JsonValue>()
    for (r in required) {
        req.add(Json.of(r))
    }
    Json.set(o, "required", JArr(req))
    return o
}

func mcpTool(name: String, desc: String, schema: JsonValue): JsonValue {
    let t = Json.obj()
    Json.set(t, "name", Json.of(name))
    Json.set(t, "description", Json.of(desc))
    Json.set(t, "inputSchema", schema)
    return t
}

/// 旧名别名工具的 schema（**机器可读**的废弃标记）。
///
/// ⚠️ 为什么要有这个：描述里那句「（旧名别名，将移除）」只有**人**看得见；
///   宿主/客户端要「别再推荐这个工具」就得有**机器可读**的字段
///   ⇒ `deprecated: true` + `replacedBy: "<新工具名>"`。
/// ⚠️ **行为不变**：别名仍走各自原有的 handler（已配好的客户端不断）——
///   标记只影响「推荐谁」，不影响「还能不能用」。
func mcpToolDeprecated(name: String, desc: String, schema: JsonValue, replacedBy: String): JsonValue {
    let t = mcpTool(name, desc, schema)
    Json.set(t, "deprecated", Json.of(true))
    Json.set(t, "replacedBy", Json.of(replacedBy))
    return t
}

/// 只读的 index 查询工具（不改任何文件；索引过期时的自愈重建只写项目库目录，不碰工作区）。
/// 顶层 let 必须先定义后使用（仓颉按文件顺序解析）——放在 mcpToolList 之前。
public let MCP_READONLY_TOOLS: Array<String> = ["index_query", "index_search", "index_grep", "index_refs",
    "index_impact", "index_outline", "get_velocity"]

/// index_search 的 kind 取值（= symKindId 的 7 个契约值）。
public let INDEX_KINDS: Array<String> = ["func", "class", "struct", "interface", "enum", "extension", "typealias"]

/// 这些工具同时返回 text 与 structuredContent；outputSchema 明示结构为对象，
/// 具体字段由各工具的 JSON 契约定义（MCP 允许 additionalProperties）。
public let MCP_STRUCTURED_TOOLS: Array<String> = ["index_gen", "index_update", "index_overview",
    "index_query", "index_search", "index_grep", "index_refs", "index_impact", "index_outline",
    "dendro_query", "confidence_query", "get_velocity"]

/// MCP 工具全集（与 `cambium tools --json` 同源能力，进程内直连）
public func mcpToolList(): JsonValue {
    let arr = ArrayList<JsonValue>()
    arr.add(mcpTool("list_projects", "列出全部已注册项目及一句话现状", mcpSchemaObject([], [])))
    arr.add(mcpTool("get_group_context", "整个项目群的 markdown 事实上下文（总览/脉搏/分支/待合入）。budget=字符预算", mcpSchemaObject([("budget", "integer", "上下文字符预算，默认 12000")], [])))
    arr.add(mcpTool("get_project_context", "单项目深度上下文（分支进度/脉搏/日志/里程碑）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("budget", "integer", "字符预算")], ["name"])))
    arr.add(mcpTool("get_project_status", "单项目完整状态 JSON（分支/提交构成/合入建议）", mcpSchemaObject([("name", "string", "项目名或 ID")], ["name"])))
    arr.add(mcpTool("get_dashboard", "跨项目聚合仪表盘（活跃度/里程碑/语言分布）", mcpSchemaObject([], [])))
    arr.add(mcpTool("get_velocity", "提交速度追踪（只读）：按 ISO 周 / 自然月的提交数、近 28 天逐日序列、7 天与 28 天环比与趋势、完整周期的每周 / 每月均值。口径：全部 ref、按作者本地日、合并提交照算；本周期标 partial=true（别拿它和完整周期比）；读不出仓库时 ok=false、数值为 -1", mcpSchemaObject([("name", "string", "项目名或 ID"), ("weeks", "integer", "周窗口长度，默认 12（2..52）")], ["name"])))
    arr.add(mcpTool("get_project_docs", "读取项目 README/AGENTS/CLAUDE 原文", mcpSchemaObject([("name", "string", "项目名或 ID")], ["name"])))
    arr.add(mcpTool("get_journal", "读取项目进度日志", mcpSchemaObject([("name", "string", "项目名或 ID"), ("limit", "integer", "条数，默认 8")], ["name"])))
    // ⚠️⚠️ #198：name 从「缺省=全部项目」改成**必填**。
    //
    // 原来这一支是全部项目里**唯一**一个「参数缺失 = 批量写」的工具：
    //     run_shallow_update {}  →  alpha：ok | beta：ok   isError=false
    // 而同族全部工具（run_deep_update / run_track / get_project_status /
    // get_journal / get_project_docs / get_project_context）在缺 name 时都
    // 老老实实报「未找到项目：」—— 因为它们走 `mcpRequireProject`。
    //
    // 为什么这是缺陷而不是特性：
    //   ① 它是**写**操作。一个漏掉的参数 = 改写注册表里**每一个**项目的
    //      文档托管区域。读操作漏参数只是少给点信息，写操作漏参数是改数据。
    //   ② 客户端早就把这条堵死了。客户端的必填清单由 CLI `tools --json` 的
    //      `params: "name"` 推出（AgentCore.engineToolDefinitions），
    //      于是 `run_shallow_update` 在客户端**必须**带 name ——
    //      缺陷 #31 修的就是这个（「空项目名在引擎侧等于整个项目群，
    //      实测会改写所有项目的 README」）。那次只加在客户端，
    //      引擎自己的 MCP 工具表里这一层**没跟上**。
    //   ③ 工具描述写的是「浅更新」——单数，默认动作与描述不符。
    // 引擎 CLI 的 `cambium update`（不带名字 = 全部）仍然保留；
    // 那是**人**敲的命令，而这里是**模型**填的参数表。
    arr.add(mcpTool("run_shallow_update", "浅更新：记录各分支进度并刷新文档托管区域。name 必填；传 * 表示整个项目群", mcpSchemaObject([("name", "string", "项目名或 ID；传 * 表示全部项目")], ["name"])))
    arr.add(mcpTool("run_deep_update", "深度更新：重写 overview/architecture/commands/history。name 必填（与 run_shallow_update / run_track 同构）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("scope", "string", "all|readme|agent")], ["name"])))
    arr.add(mcpTool("run_track", "进度快照：只写进度库不动文档", mcpSchemaObject([("name", "string", "项目名或 ID")], ["name"])))
    arr.add(mcpTool("git_op", "面板级 git 操作（白名单：pull/push/commit/stash/unstash/fetch）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("op", "string", "pull|push|commit|stash|unstash|fetch"), ("message", "string", "commit 时的提交信息")], ["name", "op"])))
    arr.add(mcpTool("list_milestones", "列出全部里程碑及 git 感知进度", mcpSchemaObject([], [])))
    arr.add(mcpTool("milestone_add", "新增里程碑（tag 存在即自动达成）", mcpSchemaObject([("project", "string", "项目名或 ID"), ("name", "string", "里程碑名"), ("tag", "string", "绑定 tag"), ("target_date", "string", "YYYY-MM-DD"), ("description", "string", "描述")], ["project", "name"])))
    // ⚠️ L3：action 清单原来漏了 reopen（处理器在 567 行支持 done|open|reopen|
    // drop|remove）—— schema 比处理器窄，模型于是不会去用那个能力。
    // schema 是给模型看的契约，不是附注：少一项就是少一个能力。
    arr.add(mcpTool("milestone_action", "里程碑状态操作", mcpSchemaObject([("project", "string", "项目名或 ID"), ("name", "string", "里程碑名"), ("action", "string", "done|open|reopen|drop|remove")], ["project", "name", "action"])))
    arr.add(mcpTool("add_project", "注册一个项目目录", mcpSchemaObject([("path", "string", "项目绝对路径"), ("name", "string", "项目名（缺省取目录名）")], ["path"])))
    // ── 图能力新工具面（第二阶段）：arch / index / confidence / render ──
    // 实现与 CLI 同源（indexRebuild / archRebuild / renderIndexCore / renderArchCore /
    // confidenceGenCore / confidenceQueryJson 等内部函数），不分叉第二实现。
    arr.add(mcpTool("arch_gen", "架构构建：模块聚合 + 分层判定 + 泳道布局（布局坐标在 modules x/y/w/h 与 lanes 里），持久化 arch.json。默认返回模块/违规摘要文本；format=json 返回 archJson 全量（不含 HTML——交互图归 render）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("format", "string", "text|json，默认 text")], ["name"])))
    arr.add(mcpTool("arch_update", "架构增量更新：源探针与 arch.json 一致则跳过（已最新），过期/缺失则重算重建（版本 +1）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("force", "boolean", "源未变也强制重建")], ["name"])))
    arr.add(mcpTool("arch_query", "架构查询：不带 module 出总览（模块 fanIn/fanOut/instability + 违规/环计数）；给 module 出单模块详情（入/出依赖逐条 + 权重）；violations=true 出违规对全清单 + 环上模块（0 条明说）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("module", "string", "模块名（目录名）"), ("violations", "boolean", "只看违规与环"), ("json", "boolean", "返回 JSON（默认 true）")], ["name"])))
    arr.add(mcpTool("index_gen", "符号级索引生成：写 codegraph.db（store_meta 含探针/版本/时间）+ index.json，返回统计（文件/符号/边/版本明话）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("depth", "integer", "目录深度，默认 6"), ("format", "string", "json|tree（回执视图），默认 json"), ("db", "boolean", "写库（默认 true）")], ["name"])))
    arr.add(mcpTool("index_update", "索引增量更新：源探针一致则跳过（已最新），过期/缺失则重建（版本 +1）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("force", "boolean", "源未变也强制重建")], ["name"])))
    arr.add(mcpTool("index_overview", "索引总览：db 的 SQL 聚合统计（符号/调用边/文件/按种类分桶）+ 版本与探针；索引过期（源码变了 / 旧结构 / 旧数据形状）先自动重建", mcpSchemaObject([("name", "string", "项目名或 ID")], ["name"])))
    arr.add(mcpTool("index_query", "索引查询：symbol 模式 = 定义处（id/qual/file:line:col/签名/可见性/声明处）+ 调用方 + 被调（每条带确信度 tier 与调用点 file:line:col）；裸名命中多个定义时 ambiguous=true 且 perDef 逐定义给出调用关系。file 模式 = 该文件符号大纲 + 调入/调出文件与权重。查不到报错，不编结果", mcpSchemaObject([("name", "string", "项目名或 ID"), ("symbol", "string", "符号：裸名、限定名（Outer.method）或 index_search 给出的 id（与 file 二选一）"), ("file", "string", "文件相对路径（与 symbol 二选一）")], ["name"])))
    // ── 成员级索引的查询工具面（只读）──
    // 典型链路：index_search 拿到 qual/id → index_query 看定义与调用关系 →
    // index_refs 看每个调用点 → index_impact 看改它波及谁；index_outline 看一个文件的骨架；
    // index_grep 直接搜工作区文本（不依赖索引）。
    arr.add(mcpTool("index_search", "符号模糊搜索：按名字/限定名找符号（大小写不敏感；名字精确相等 > 限定名相等 > 名字前缀 > 子串 > 子序列），每条带稳定 id、qual、file:line:col、签名与 score。拿不准全名时先用它，再把 id 或 qual 交给 index_query / index_refs / index_impact", mcpSchemaObject([("name", "string", "项目名或 ID"), ("pattern", "string", "搜索模式：名字或片段"), ("kind", "string", "按种类过滤：func|class|struct|interface|enum|extension|typealias"), ("lang", "string", "按语言过滤：swift|kotlin|java|ts|python|go|rust|cangjie|c"), ("limit", "integer", "至多返回条数，默认 30（超出时 truncated=true）"), ("file", "string", "只在这个文件（相对路径）里找")], ["name", "pattern"])))
    arr.add(mcpTool("index_grep", "工作区文本搜索（定字符串，不是正则）：扫描索引器会扫的那些源码文件，返回 file:line:col、行文本与上下文行。不依赖索引——没建过索引、索引过期都能搜。查调用点请用 index_refs（它按符号解析，不受同名变量/注释干扰）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("pattern", "string", "要搜索的字面文本"), ("ignoreCase", "boolean", "忽略 ASCII 大小写，默认 false"), ("limit", "integer", "至多返回条数，默认 200"), ("context", "integer", "每个命中前后各带几行上下文，默认 0，至多 20"), ("glob", "string", "只搜路径匹配的文件（* 与 ? 通配，如 *.kt）")], ["name", "pattern"])))
    arr.add(mcpTool("index_refs", "引用点：解析到某符号定义的每一个调用点（file:line:col、接收者、确信度 tier、所在函数 caller/callerQual/callerFile/callerLine）。改签名前用它找全要动的地方", mcpSchemaObject([("name", "string", "项目名或 ID"), ("symbol", "string", "符号：裸名、限定名（Outer.method）或 id")], ["name", "symbol"])))
    arr.add(mcpTool("index_impact", "影响面：沿 direct/resolved 调用边反向求传递闭包——这个符号改了，哪些符号会跟着坏（每个带 distance 距离），并按文件汇总。词法级结果，不是编译器闭包；guessed 边不参与", mcpSchemaObject([("name", "string", "项目名或 ID"), ("symbol", "string", "符号：裸名、限定名（Outer.method）或 id"), ("depth", "integer", "传递深度，默认 4")], ["name", "symbol"])))
    arr.add(mcpTool("index_outline", "文件大纲：一个文件里的全部符号（种类、qual、file:line:col、行范围、签名、可见性、仅声明的标记）+ 调入/调出文件与权重。读一个陌生文件前先看它", mcpSchemaObject([("name", "string", "项目名或 ID"), ("file", "string", "文件相对路径")], ["name", "file"])))
    let dendroGenSchema = mcpSchemaObject([("name", "string", "项目名或 ID"), ("format", "string", "text|json|llm（llm = 可直接喂给模型的逐条复核提示词），默认 json"), ("no_ast", "boolean", "跳过语法树层（纯词法）"), ("db", "boolean", "额外写 confidence.db")], ["name"])
    arr.add(mcpTool("dendro_gen", "置信度生成：前置自愈索引（过期先重建并披露）→ 结构性疑点确定性度量 → 持久化 confidence.json（render index --confidence 的消费端就吃它）。no_ast=true 跳过语法树层；db=true 额外写 confidence.db", dendroGenSchema))
    // 旧名别名（品牌升级：置信度模块 → Dendro）：同一份 schema、同一套 handler，只换名字 + 废弃标记
    arr.add(mcpToolDeprecated("confidence_gen", "置信度生成（旧名别名，将移除 → dendro_gen）", dendroGenSchema, "dendro_gen"))
    let dendroQuerySchema = mcpSchemaObject([("name", "string", "项目名或 ID"), ("file", "string", "按文件过滤（精确或路径后缀）"), ("symbol", "string", "按符号过滤"), ("kind", "string", "按类别 id 过滤（如 orphan）"), ("weight", "integer", "按权重下限过滤"), ("top", "integer", "取前 N 条"), ("json", "boolean", "返回 JSON（默认 true）")], ["name"])
    arr.add(mcpTool("dendro_query", "置信度快照查询：只读持久化 confidence.json，绝不重算（报告缺席报错，提示先 dendro_gen）。无过滤出总览（分数/维度/罚分 Top/限流披露）；file/symbol/kind/weight/top 过滤 findings；回执恒带快照元信息（generatedAt + 依据的索引版本）。每条 finding 带 id / qual——挂靠符号的稳定 id 与限定名，与 codegraph.db 的 nodes.sid 同一个键，可直接交给 index_refs / index_query（定位不到为空串）。structuredContent 与文本是同一份 JSON", dendroQuerySchema))
    // 旧名别名（品牌升级：置信度模块 → Dendro）：同一份 schema、同一套 handler，只换名字 + 废弃标记
    arr.add(mcpToolDeprecated("confidence_query", "置信度快照查询（旧名别名，将移除 → dendro_query）", dendroQuerySchema, "dendro_query"))
    arr.add(mcpTool("render", "渲染交付物：持久化 payload → 单文件交互 HTML（落盘到项目库，回执只带路径与复用/新绘判定，不内塞 HTML 全文）。target=arch|index|check；confidence=true 时 index 叠加 confidence.json——快照缺席则纯结构渲染并注明；快照依据的 indexUpdateCount 与当前索引版本不一致则不叠加旧快照，回执 confidence=stale、staleConfidence=true、confidenceIndexUpdateCount=<快照依据的版本>（先调 dendro_gen）；staleConfidence 恒发；target=check 时只探测产物存在性（**绝不自愈重建**），需同时给 artifact=arch|index——图谱生成工作流（skill graph）用它验证产物；force=true 强制重绘", mcpSchemaObject([("name", "string", "项目名或 ID"), ("target", "string", "arch|index|check，默认 index"), ("artifact", "string", "target=check 时必填：arch|index"), ("confidence", "boolean", "index 叠加 confidence.json（仅当它与当前索引版本一致）"), ("force", "boolean", "强制重绘")], ["name"])))
    // ── CodeGraph：代码图谱（仓颉引擎的确定性词法分析，零依赖）──
    // ⚠️ 改名期兼容：旧 codegraph_*（patch 两工具除外）保留为**别名**——
    //    执行仍走各自原有的 handler（行为不变，已配好的客户端不断），
    //    描述尾注「（旧名别名，将移除）」提醒模型优先用新工具面。
    arr.add(mcpToolDeprecated("codegraph_overview", "代码图谱概览：文件/符号/引用边统计，按语言与符号种类分桶（旧名别名，将移除——新面用 index_overview / index_gen）", mcpSchemaObject([("name", "string", "项目名或 ID")], ["name"]), "index_overview"))
    arr.add(mcpToolDeprecated("codegraph_tree", "索引关系树：目录→文件→符号（JSON 形态为全量图：文件事实 + import 边 + 引用边）（旧名别名，将移除——新面用 index_gen / index_query）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("depth", "integer", "目录深度，默认 6")], ["name"]), "index_query"))
    arr.add(mcpToolDeprecated("codegraph_symbol", "符号定位：定义处 + 词法引用文件（旧名别名，将移除——新面用 index_query）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("symbol", "string", "符号名")], ["name", "symbol"]), "index_query"))
    arr.add(mcpToolDeprecated("codegraph_impact", "影响面分析：符号定义 + 引用文件 + 受影响符号（词法文件级粒度，非语义调用图）（旧名别名，将移除）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("symbol", "string", "符号名")], ["name", "symbol"]), "index_query"))
    arr.add(mcpToolDeprecated("codegraph_arch", "技术架构图：模块聚合 + 分层判定（治理信号：分层违规/依赖环）。format=html 出零依赖单文件交互图（关系连线/模块下钻/搜索/主题全内建），客户端与用户直接渲染该文件；另有 mermaid / dot / json（旧名别名，将移除——新面用 arch_gen / render）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("format", "string", "html|mermaid|dot|json，默认 html")], ["name"]), "arch_gen"))
    let dendroPatchSchema = mcpSchemaObject([("name", "string", "项目名或 ID"), ("patch_path", "string", "unified diff 文件路径")], ["name", "patch_path"])
    arr.add(mcpTool("dendro_patch_confidence", "补丁级置信度 Layer 1（算法层）：S1..S10 信号 + certain/uncertain 分层。uncertain 是给 Agent 的待办清单（配合 --skill 的任务说明）。name=项目名，patch_path=diff 文件路径", dendroPatchSchema))
    // 旧名别名（品牌升级：置信度模块 → Dendro）：同一份 schema、同一套 handler，只换名字 + 废弃标记
    arr.add(mcpToolDeprecated("codegraph_patch_confidence", "补丁级置信度 Layer 1（旧名别名，将移除 → dendro_patch_confidence）", dendroPatchSchema, "dendro_patch_confidence"))
    let dendroMergeSchema = mcpSchemaObject([("algorithm_json", "string", "Layer 1 输出的 JSON 文本"), ("agent_json", "string", "Layer 2 输出的 JSON 文本")], ["algorithm_json", "agent_json"])
    arr.add(mcpTool("dendro_patch_merge", "补丁级置信度 Layer 3（合并器）：algorithm.json + agent.json → final.json。规则：agent resolved ×0.9 / unresolved 计负分 / ambiguous 0.5 / 未处理 deferred 0.5", dendroMergeSchema))
    // 旧名别名（品牌升级：置信度模块 → Dendro）：同一份 schema、同一套 handler，只换名字 + 废弃标记
    arr.add(mcpToolDeprecated("codegraph_patch_merge", "补丁级置信度 Layer 3（合并器）（旧名别名，将移除 → dendro_patch_merge）", dendroMergeSchema, "dendro_patch_merge"))
    arr.add(mcpToolDeprecated("codegraph_confidence", "代码置信度：结构性疑点（孤儿/占位/吞错/魔法数/重复体…）的确定性度量。被动能力——只在本工具被显式调用时分析。format=json|text|llm（llm 产出可直接喂模型的逐条复核提示词）（旧名别名，将移除——新面用 confidence_gen / confidence_query）", mcpSchemaObject([("name", "string", "项目名或 ID"), ("format", "string", "json|text|llm，默认 json")], ["name"]), "confidence_gen"))
    // 只读工具带 `annotations.readOnlyHint`（MCP 工具注解：宿主据此免确认直接执行）。
    // 清单行保持 `arr.add(mcpTool("…"))` 的标准形态（schema 与处理器一致性的 lint 按它解析），
    // 注解在这里统一补，不另造第二种构造器。
    for (t in arr) {
        let n = Json.strAt(t, "name", "")
        if (MCP_READONLY_TOOLS.contains(n)) {
            let a = Json.obj()
            Json.set(a, "readOnlyHint", Json.of(true))
            Json.set(t, "annotations", a)
        }
        if (MCP_STRUCTURED_TOOLS.contains(n)) {
            let out = Json.obj()
            Json.set(out, "type", Json.of("object"))
            Json.set(out, "additionalProperties", Json.of(true))
            Json.set(t, "outputSchema", out)
        }
    }
    let o = Json.obj()
    Json.set(o, "tools", JArr(arr))
    return o
}
