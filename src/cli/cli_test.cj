// CLI 层测试：位置参数解析与展示行格式。
package cambium.cli

import std.collection.*
import std.convert.*
import std.env.*
import std.unittest.*
import std.unittest.testmacro.*
import cambium.flow.*
import cambium.graph.*
import cambium.kernel.*
import cambium.util.*
import cambium.dendro.*

@Test
func testUpdateCliDefaultsToPullAndNoDocs(): Unit {
    let base = "/tmp/deepgit-update-cli-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(base)
    try {
        gitRun(base, ["init", "-b", "main"], false)
        gitRun(base, ["config", "user.name", "t"], false)
        gitRun(base, ["config", "user.email", "t@t"], false)
        writeFileAtomic(base + "/a.txt", "a")
        gitRun(base, ["add", "."], false)
        gitRun(base, ["commit", "-m", "feat: init"], false)
        let (_, added) = addProject(base, "p", ArrayList<String>(), testHome)
        @Assert(added)
        let ctx = CliContext(ArrayList<String>(["update", "p"]))
        let rc = cmdUpdate(ArrayList<String>(["p"]), ctx)
        @Assert(rc == 0)
        // 浅更新默认只拉取 + 记进度；没有 --docs 时不得新建 README。
        @Assert(!fileExists(base + "/README.md"))
    } finally {
        exitTestHome()
        removePathIfExists(base)
        removePathIfExists(testHome)
    }
}

// ------------------------------ 测试 ------------------------------

@Test
func testPositionalsOnlySkipsValueFlagPairs(): Unit {
    let args = ArrayList<String>(["status", "--source", "hook", "-q", "proj"])
    let refs = positionalsOnly(args, VALUE_FLAGS)
    // --source 与它的值 hook 都不算位置参数；-q 是短 flag
    @Assert(refs.size == 2)
    @Assert(refs[0] == "status")
    @Assert(refs[1] == "proj")
}

@Test
func testValueFlagsValueIsNeverTreatedAsProject(): Unit {
    // 行为级回归：带值 flag 的「值」绝不能被当成位置参数（项目名）。
    // 曾经的缺陷：--note / --limit / --dir 不在 VALUE_FLAGS 里，于是
    //   cambium update p --note "shipped v2"  → 未找到项目：shipped v2
    //   cambium journal p --limit 5            → 未找到项目：5
    // 且 findProjectIn 有名称子串那一级，值若是某项目名的 ≥2 字符子串且唯一还会命中那个项目（路径子串已拆掉）。
    //
    // 这个测试按行为断言，而不是抄 VALUE_FLAGS 自身 —— 抄写式断言发现不了清单缺项。
    // 新增任何 `flagValue(x, "--foo")` 时，必须把 --foo 同时加进 cases 和 VALUE_FLAGS。
    // ⚠️ --host 已从 VALUE_FLAGS 删除（本轮审查：HTTP 层遗留死 flag，
    // 全仓零 flagValue/hasFlag 消费点）；它现在归 testUnknownFlagsAreRejected 管 ——
    // 再传就是「未知 flag」exit 2，而不是被静默吞值。
    // （--port 2027-01-02 起是 `cambium web` 的带值参数，在下面的 cases 里。）
    let cases: Array<String> = [
        "--name", "--depth", "--docs", "--scope", "--branch",
        "--source", "--tag", "--date", "--desc", "--out", "--message",
        "--budget", "--dir", "--limit", "--note", "--format", "--patch", "--file",
        // 成员级索引（index search / grep / impact）：值的形状恰好像项目名
        // （--lang kotlin、--glob *.kt、--context 2），漏登记就会去查叫 kotlin 的项目
        "--lang", "--context", "--glob",
        // 网页控制台（2027-01-02）：--port 的值是数字，漏登记会被当项目名解析
        "--port",
    ]
    for (f in cases) {
        let args = ArrayList<String>(["someproject", f, "VALUE_THAT_IS_A_PROJECT_NAME"])
        let refs = positionalsOnly(args, VALUE_FLAGS)
        // 只应剩下真正的项目名
        @Assert(refs.size == 1)
        @Assert(refs[0] == "someproject")

        // 同一份清单还驱动 validateValueFlags：漏登记的 flag 既不会被剔除，
        // 缺值时也不会被拦下（`add <path> --name --note` 曾把项目注册成 "--note"）。
        // 两个契约绑在同一个循环里，漏一处就红。
        var threw = false
        try {
            validateValueFlags(ArrayList<String>(["someproject", f]))
        } catch (e: DgError) {
            threw = true
            @Assert(e.exitCode == 2)
        }
        @Assert(threw)
    }
}

@Test
func testConfigSetRejectsNonNumericInsteadOfSilentlyKeepingOld(): Unit {
    // 原实现用 parseInt(value, 旧值)，解析失败回退旧值，调用方却打印「已设置 <新值>」
    // 并退出 0 —— 值其实没变，用户以为改好了。
    var threw = false
    try {
        let _ = configSetValue(Config.defaults(), "update.maxShallowBranches", "abc")
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threw)

    // 负数 backupKeep 会让 pruneBackups 清空备份目录，必须拒绝
    var threwNeg = false
    try {
        let _ = configSetValue(Config.defaults(), "update.backupKeep", "-1")
    } catch (e: DgError) {
        threwNeg = true
    }
    @Assert(threwNeg)

    // 合法值仍要能写入
    let ok = configSetValue(Config.defaults(), "update.maxShallowBranches", "5")
    @Assert(ok.maxShallowBranches == 5)
}

/// #194：未知配置键在**读侧**也必须失败，且与写侧同一退出码。
///
/// 原来 `configGetValue` 的兜底是 `Json.null()` + rc=0，而 `configSetValue`
/// 报「未知配置键」+ exit 2。同一批键，两套判据、两种结论 ——
/// 脚本没法分辨「我拼错了键」和「这个键的值恰好是空」。
@Test
func testConfigGetUnknownKeyFailsLikeSetDoes(): Unit {
    let cfg = Config.defaults()
    var getThrew = false
    var getCode: Int64 = -1
    try {
        let _ = configGetValue(cfg, "瞎写的键")
    } catch (e: DgError) {
        getThrew = true
        getCode = e.exitCode
    }
    var setThrew = false
    var setCode: Int64 = -1
    try {
        let _ = configSetValue(cfg, "瞎写的键", "x")
    } catch (e: DgError) {
        setThrew = true
        setCode = e.exitCode
    }
    @Assert(getThrew)
    @Assert(setThrew)
    @Assert(getCode == setCode)
    @Assert(getCode == 2)
}

/// #194：读与写必须是**同一份**键清单。
///
/// 两份独立 `match` 漂移过一次：`hooks.mode` 是引擎自己写进 config.json、
/// 自己 `loadConfig` 会读的键，读侧没它、写侧也没有它 ——
/// 用户既查不到也改不了一个引擎自己维护的配置。
/// 只钉「最显眼的那一对」没用，这里把键表整个钉住。
@Test
func testConfigReadAndWriteCoverTheSameKeys(): Unit {
    let cfg = Config.defaults()
    // 键表就是唯一来源：改它时两边必须一起改。
    let keys = configKnownKeys()
    @Assert(keys.size >= 4)

    for (k in keys) {
        // 读：每个键都读得出（不许有「只写不读」）
        var readOk = true
        try {
            let _ = configGetValue(cfg, k)
        } catch (e: DgError) {
            readOk = false
        }
        @Assert(readOk)
        // 写：每个键都用**它自己的合法样例值**设得上。
        //
        // ⚠️ 原来这里塞的是一个占位串 `"1"`（roots 除外）。`language` 有了校验之后
        //（#203）`"1"` 立刻非法 —— 这条测试因此变红。
        // 修法**不是**给 language 特殊-case：那等于把校验放宽回「任意值」，
        // 正好抵消 #203。要么放宽判据、要么承认「每个键的合法值不同」，
        // 后者才是事实：样例值收在 configKeySample（与 configKnownKeys 成对维护）。
        let sample = configKeySample(k)
        // 新键漏登记样例值就红，不给它偷偷滑过去的余地
        @Assert(sample.isSome())
        var writeOk = true
        try {
            let _ = configSetValue(cfg, k, sample.getOrThrow())
        } catch (e: DgError) {
            writeOk = false
        }
        @Assert(writeOk)
        // 样例值必须**真被读回来** —— 写进去了但读出来是别的/null，就是 #202 那种谎报成功
        let back = Json.pretty(configGetValue(cfg, k))
        @Assert(back != "null")
        @Assert(back.size > 0)
    }

    // 反向：已删除的键必须**两端都**拒绝。
    // `server.port` 曾是 `config set` 打印「✓ 已设置」而零消费方的死键（#194），
    // `hooks.mode` 曾是引擎自己维护却查不到也改不了的键。
    for (dead in ["server.port", "server.host", "hooks.mode"]) {
        var r = false
        try {
            let _ = configGetValue(cfg, dead)
        } catch (e: DgError) {
            r = true
        }
        @Assert(r)
        var w = false
        try {
            let _ = configSetValue(cfg, dead, "x")
        } catch (e: DgError) {
            w = true
        }
        @Assert(w)
    }
}

@Test
func testMilestoneLineFormatting(): Unit {
    let it = Json.obj()
    Json.set(it, "projectName", Json.of("demo"))
    Json.set(it, "name", Json.of("v1.0"))
    Json.set(it, "status", Json.of("open"))
    Json.set(it, "targetDate", Json.of("2026-12-01"))
    Json.set(it, "daysToTarget", Json.of(62))
    Json.set(it, "commitsSince", Json.of(12))
    Json.set(it, "tagReached", Json.of(false))
    Json.set(it, "overdue", Json.of(false))
    let line = milestoneLine(it, "zh")
    @Assert(line.contains("demo｜v1.0"))
    @Assert(line.contains("进行中"))
    @Assert(line.contains("还剩 62 天"))
    @Assert(line.contains("12 提交"))
    // en 分支（M15 残留：本行原先整行硬编码中文）
    @Assert(milestoneLine(it, "en").contains("in progress"))
    @Assert(milestoneLine(it, "en").contains("62 days left"))
    @Assert(milestoneLine(it, "en").contains("12 commits since creation"))

    // 逾期展示
    let od = Json.obj()
    Json.set(od, "projectName", Json.of("demo"))
    Json.set(od, "name", Json.of("old"))
    Json.set(od, "status", Json.of("open"))
    Json.set(od, "targetDate", Json.of("2026-01-01"))
    Json.set(od, "daysToTarget", Json.of(-9))
    Json.set(od, "commitsSince", Json.of(0))
    Json.set(od, "tagReached", Json.of(false))
    Json.set(od, "overdue", Json.of(true))
    @Assert(milestoneLine(od, "zh").contains("已逾期"))
    @Assert(milestoneLine(od, "zh").contains("逾期 9 天"))
    @Assert(milestoneLine(od, "en").contains("overdue"))
    @Assert(milestoneLine(od, "en").contains("9 days overdue"))
}

/// 认不出的 status 不得渲染成「进行中」（本轮审查，对齐 report 出口三态）。
///
/// 原来 milestoneLine 的 `case _` 同时兜住 open 与**一切认不出的 status**，
/// 而 report 出口（flow/report.cj milestoneCellStatus）上一轮已改为三态 ——
/// 同一份数据 milestone list 说「进行中」、report 说「? 无法核验」，两个出口两种口径。
/// 认不出的 status 哪怕标了 overdue 也不许渲染「已逾期」：逾期判定依赖
/// status=="open"，status 连认都认不出时 overdue 不可信（与 report 同一条理由）。
@Test
func testMilestoneLineUnrecognizedStatusIsUnverifiableNotInProgress(): Unit {
    let it = Json.obj()
    Json.set(it, "projectName", Json.of("demo"))
    Json.set(it, "name", Json.of("v2.0"))
    Json.set(it, "status", Json.of("active"))
    Json.set(it, "targetDate", Json.of(""))
    Json.set(it, "daysToTarget", Json.of(-1))
    Json.set(it, "commitsSince", Json.of(0))
    Json.set(it, "tagReached", Json.of(false))
    Json.set(it, "overdue", Json.of(true))   // 哪怕 overdue=true 也不许借机渲染「已逾期」
    let zh = milestoneLine(it, "zh")
    @Assert(!zh.contains("进行中"))
    @Assert(!zh.contains("已逾期"))
    @Assert(zh.contains("无法核验"))
    // 值本身必须披露（对齐 report milestoneCellNote 的「未知状态：X」口径）：
    // 只说「有问题」不说「为什么」，读者无从去 milestones.json 核对数据。
    @Assert(zh.contains("未知状态"))
    @Assert(zh.contains("active"))
    // en 分支同口径（M15：本行曾被整行硬编码中文）
    let en = milestoneLine(it, "en")
    @Assert(!en.contains("in progress"))
    @Assert(en.contains("unverifiable"))
    @Assert(en.contains("unknown status"))

    // 对照组：认得出的状态不受影响（修复不许把正常状态改坏）
    let ok = Json.obj()
    Json.set(ok, "projectName", Json.of("demo"))
    Json.set(ok, "name", Json.of("v1"))
    Json.set(ok, "status", Json.of("open"))
    Json.set(ok, "targetDate", Json.of(""))
    Json.set(ok, "daysToTarget", Json.of(-1))
    Json.set(ok, "commitsSince", Json.of(0))
    Json.set(ok, "tagReached", Json.of(false))
    Json.set(ok, "overdue", Json.of(false))
    @Assert(milestoneLine(ok, "zh").contains("进行中"))
    @Assert(!milestoneLine(ok, "zh").contains("无法核验"))

    // 判定本身：open/done/dropped/unknown 之外全是「认不出」
    @Assert(unrecognizedMilestoneStatus("active"))
    @Assert(unrecognizedMilestoneStatus(""))
    @Assert(unrecognizedMilestoneStatus("in_progress"))
    @Assert(!unrecognizedMilestoneStatus("open"))
    @Assert(!unrecognizedMilestoneStatus("done"))
    @Assert(!unrecognizedMilestoneStatus("dropped"))
    @Assert(!unrecognizedMilestoneStatus("unknown"))
}

/// 端到端：用 setMilestoneStatus 把 "active" 写进真实 milestones.json
///（kernel 侧不校验枚举，与 dashboard.cj 的 testUnrecognizedMilestoneStatusIsCountedNotDropped
/// 同款手法），再走 cmdMilestone 的 list 分支**同一条数据管线**
///（loadMilestonesChecked → milestoneListSelection → milestoneJson → milestoneLine），
/// 断言文本行不出现「进行中」、出现「无法核验」。
/// 不直接调 cmdMilestone 是因为它的文本出口走 printOut（stdout），断言不到。
@Test
func testMilestoneListPipelineRendersUnrecognizedStatusAsUnverifiable(): Unit {
    let base = "/tmp/deepgit-msactive-${nowMillis()}"
    let repo = base + "/repo"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        ensureDir(repo)
        gitRun(repo, ["init", "-b", "main"], false)
        writeFileAtomic(repo + "/a.txt", "1")
        gitRun(repo, ["add", "."], false)
        gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], false)
        let (p, okProj) = addProject(repo, "active-demo", ArrayList<String>(), "")
        @Assert(okProj)
        let (_, created) = addMilestone(p.id, "v-active", "", "", "")
        @Assert(created)
        // kernel 不校验枚举：写一个引擎认不出的状态
        @Assert(setMilestoneStatus(p.id, "v-active", "active"))

        // 与 cmdMilestone 的 list 分支逐环相同（除 printOut 本身）
        let projects = ArrayList<ProjectEntry>([p])
        let (allMs, _) = loadMilestonesChecked()
        let sel = milestoneListSelection(projects, allMs)
        // 前提守卫：条目没进来时下面全空转成绿（不变量 18）
        @Assert(sel.matched.size == 1)
        for (m in sel.matched) {
            let mp = m[0]
            let ms = m[1]
            let item = milestoneJson(mp, milestoneProgress(ms, mp.path, ""))
            // 前提守卫：状态必须原样流到 JSON（milestoneProgress 的 effective
            // 只在 open 时改写；被改写则测的是别的路径）
            @Assert(Json.strAt(item, "status", "") == "active")
            let line = milestoneLine(item, "zh")
            @Assert(!line.contains("进行中"))
            @Assert(line.contains("无法核验"))
            @Assert(line.contains("active"))
        }
    } finally {
        exitTestHome()
        removePathIfExists(repo)
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

@Test
func testMilestoneJsonRoundTrip(): Unit {
    let base = "/tmp/deepgit-mj-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)
    let (m, _) = addMilestone("p_rt", "v2.0", "desc", "2027-06-01", "v2.0.0")
    let p = ProjectEntry("p_rt", "demo", "/tmp/nowhere", "git", "", nowIso(), ArrayList<String>(), false)
    let prog = milestoneProgress(m, "", "")
    let j = milestoneJson(p, prog)
    @Assert(Json.strAt(j, "projectName", "") == "demo")
    @Assert(Json.strAt(j, "tagName", "") == "v2.0.0")
    @Assert(Json.strAt(j, "targetDate", "") == "2027-06-01")
    exitTestHome()
    removePathIfExists(base)
}

@Test
func testCmdContextRejectsMultipleProjects(): Unit {
    // 原实现只取 refs[0]，多余项目名被静默忽略，调用方以为全部生效了
    // 注意：cmd* 收到的是已剥离命令名的 rest，命令名不在其中
    let rest = ArrayList<String>(["aaa", "bbb"])
    let ctx = CliContext(ArrayList<String>(["context"]))
    var threw = false
    try {
        cmdContext(rest, ctx)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threw)
}

@Test
func testCmdContextUnknownProjectFailsLoudly(): Unit {
    // 原实现把 buildAgentContext 生成的错误文本当作正常 context 字段输出并 exit 0，
    // 自动化消费者只能靠字符串匹配才能发现失败。现在必须以 NOT_FOUND(1) 退出。
    let base = "/tmp/deepgit-ctx-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)
    let rest = ArrayList<String>(["__no_such_project__"])
    let ctx = CliContext(ArrayList<String>(["context"]))
    var threw = false
    try {
        cmdContext(rest, ctx)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 1)
    }
    @Assert(threw)
    exitTestHome()
    removePathIfExists(base)
}

@Test
func testDocsPayloadAttributesEveryEntry(): Unit {
    // 不带项目名调用 docs 会平铺多个项目的文档；每条必须带 project 才可归属。
    let base = "/tmp/deepgit-docs-${nowMillis()}"
    let a = base + "/alpha"
    let b = base + "/beta"
    ensureDir(a)
    ensureDir(b)
    writeFileAtomic(a + "/README.md", "# Alpha\n")
    writeFileAtomic(b + "/README.md", "# Beta\n")

    let pa = ProjectEntry("p_a", "alpha", a, "git", "", nowIso(), ArrayList<String>(), false)
    let pb = ProjectEntry("p_b", "beta", b, "git", "", nowIso(), ArrayList<String>(), false)
    let both = ArrayList<ProjectEntry>([pa, pb])
    let payload = docsPayload(both, Config.defaults())

    let docs = Json.arrAt(payload, "docs")
    @Assert(docs.size > 0)
    // 每一条都必须能说清自己属于哪个项目
    for (d in docs) {
        let owner = Json.strAt(d, "project", "")
        @Assert(owner == "alpha" || owner == "beta")
        // 内容也要能对上所属项目
        let content = Json.strAt(d, "content", "")
        if (owner == "alpha") {
            @Assert(content.contains("Alpha"))
        } else {
            @Assert(content.contains("Beta"))
        }
    }
    // 多项目时 envelope 不给单一 project
    @Assert(!Json.has(payload, "project"))

    // 单项目时 envelope 带 project（与 /api/docs 对齐）
    let one = ArrayList<ProjectEntry>([pa])
    let single = docsPayload(one, Config.defaults())
    @Assert(Json.strAt(single, "project", "") == "alpha")

    removePathIfExists(base)
}

@Test
func testDocsPayloadDisclosesUnreadableInsteadOfShorteningArray(): Unit {
    // docs 数组少一条，消费方无从判断是「这个项目没有 README」还是「读不出来」。
    // 契约：unreadable 键**一直存在**（空时是空数组），
    // 读失败的文档按项目点名，而不是从数组里悄悄消失。
    let base = "/tmp/deepgit-docsp-${nowMillis()}"
    let a = base + "/alpha"
    let b = base + "/beta"
    ensureDir(a)
    ensureDir(b)
    writeFileAtomic(a + "/README.md", "# Alpha\n")
    // beta 的 README 存在但是目录 → 存在性为真、读取必失败
    ensureDir(b + "/README.md")

    let pa = ProjectEntry("p_a", "alpha", a, "git", "", nowIso(), ArrayList<String>(), false)
    let pb = ProjectEntry("p_b", "beta", b, "git", "", nowIso(), ArrayList<String>(), false)
    let payload = docsPayload(ArrayList<ProjectEntry>([pa, pb]), Config.defaults())

    // 键必须存在，哪怕没人失败
    @Assert(Json.has(payload, "unreadable"))
    // 好的那份照常在数组里
    let docs = Json.arrAt(payload, "docs")
    @Assert(docs.size == 1)
    @Assert(Json.strAt(docs[0], "project", "") == "alpha")
    // 坏的那份被点名，且带上项目归属
    let unread = Json.arrAt(payload, "unreadable")
    @Assert(unread.size == 1)
    @Assert(Json.strAt(unread[0], "project", "") == "beta")
    @Assert(Json.strAt(unread[0], "unreadable", "") == "README.md")

    // 全部可读时 unreadable 是空数组而不是缺键
    let okPayload = docsPayload(ArrayList<ProjectEntry>([pa]), Config.defaults())
    @Assert(Json.has(okPayload, "unreadable"))
    @Assert(Json.arrAt(okPayload, "unreadable").size == 0)

    removePathIfExists(base)
}

@Test
func testDoubleDashEndsFlagParsing(): Unit {
    // `--` 以前只是个「无值 flag」被跳过，后面仍然在 flag 空间里：
    //   cambium report -- --out /tmp/x.md   → --out 被正常解析，报告写进了 /tmp/x.md
    // 调用方以为自己传的是字面量，实际被引擎改了行为。现在 `--` 之后一律字面量。
    let args = ArrayList<String>(["update", "--", "--note", "v2 release"])

    // 位置参数：-- 之后全部保留
    let refs = positionalsOnly(args, VALUE_FLAGS)
    @Assert(refs.size == 3)
    @Assert(refs[0] == "update")
    @Assert(refs[1] == "--note")
    @Assert(refs[2] == "v2 release")

    // flag 查找不得越过 --
    @Assert(flagValue(args, "--note").isNone())

    // -- 之后是字面量，不该触发「带值 flag 缺值」报错
    validateValueFlags(args)

    // -- 之前仍然是 flag 空间
    let before = ArrayList<String>(["update", "--out", "/tmp/x.md", "--", "--weird-proj"])
    @Assert(flagValue(before, "--out").getOrThrow() == "/tmp/x.md")
    @Assert(positionalsOnly(before, VALUE_FLAGS).size == 2)

    // hasFlag 同样不得越过 --
    @Assert(!hasFlag(ArrayList<String>(["remove", "p", "--", "--purge"]), "--purge"))
    @Assert(hasFlag(ArrayList<String>(["remove", "p", "--purge"]), "--purge"))
}

@Test
func testValueFlagMissingValueFailsLoudly(): Unit {
    // 原实现 flagValue() 只看下一个 token，于是
    //   cambium add <path> --name --note  → 项目被真的注册成 "--note"（数据污染）
    //   cambium report --out              → 静默回落到默认路径，exit 0
    // 两种都必须在分发前就被拦下，且以 usage 错误（exit 2）退出。

    // 1) 带值 flag 后面紧跟另一个 flag
    var threw = false
    try {
        validateValueFlags(ArrayList<String>(["add", "/tmp/x", "--name", "--note"]))
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
        @Assert(e.message.contains("--name"))
    }
    @Assert(threw)

    // 2) 带值 flag 位于末尾，完全没有值
    threw = false
    try {
        validateValueFlags(ArrayList<String>(["report", "--out"]))
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threw)

    // 3) 正常调用不得被误伤：普通 flag 后面没有值是合法的
    validateValueFlags(ArrayList<String>(["report", "--json"]))
    validateValueFlags(ArrayList<String>(["remove", "projA", "--purge"]))
    validateValueFlags(ArrayList<String>(["journal", "projA", "--limit", "5"]))

    // 4) 逃生舱：值确实以 - 开头时用 --flag=值 单 token 形式，必须仍然可用
    //    （commit message 传 "--amend" 这类场景靠它）
    validateValueFlags(ArrayList<String>(["report", "--out=--weird"]))
    // 单横线开头的值也放行（commit message 传 "-Werror" 这类场景）
    validateValueFlags(ArrayList<String>(["journal", "projA", "--limit", "-5"]))
}

@Test
func testDefaultReportPathNeverCollides(): Unit {
    // 原实现用 nowMillis() % 100000 做后缀，而该值每 100 秒回绕一次：
    // 相隔 100 秒、毫秒偏移相同的两次生成得到同一文件名，后一次静默覆盖前一份
    // （定时任务按整点跑最容易踩到，历史报告全丢）。
    let base = "/tmp/deepgit-rep-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)

    let first = defaultReportPath()
    @Assert(first.endsWith(".md"))
    @Assert(first.contains("/reports/report-"))

    // 占位后立刻再取一次：即使落在同一毫秒，也必须换名而不是覆盖
    ensureDir(dirname(first))
    writeFileAtomic(first, "FIRST")
    let second = defaultReportPath()
    @Assert(second != first)
    @Assert(fileExists(first))
    @Assert(readFileTextOr(first, "") == "FIRST")

    // 再占位一次，序号必须继续递增（-02 / -03），不能又回到 first
    ensureDir(dirname(second))
    writeFileAtomic(second, "SECOND")
    let third = defaultReportPath()
    @Assert(third != first)
    @Assert(third != second)

    exitTestHome()
    removePathIfExists(base)
}

@Test
func testCmdReportRejectsMultipleProjects(): Unit {
    // 原实现只取 refs[0]，第二个项目名被静默忽略：用户以为导出的是两个项目的
    // 全景报告，实际只有第一个，报告正文里也不会有任何提示。
    let base = "/tmp/deepgit-rpt-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)
    let rest = ArrayList<String>(["aaa", "bbb"])
    let ctx = CliContext(ArrayList<String>(["report"]))
    var threw = false
    try {
        cmdReport(rest, ctx)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threw)
    exitTestHome()
    removePathIfExists(base)
}

/// #184 接缝回归：**端到端跑 cmdReport**，钉住整群报告的接线。
///
/// 为什么必须在 cli 包里跑，而不是只测 `buildDashboard`：
/// 上一版的回归测试在 flow/dashboard.cj 里自己调
/// `buildDashboard(reg.projects, ...)` —— 它只证明了「渲染函数给什么数就写什么数」，
/// 根本没经过 `cmdReport` 那个决定「传什么进去」的地方。
/// 于是把 `let dashProjects = targets` 改回错误版本，测试**照样全绿**（负控验证时实测），
/// 而真实 `cambium report` 输出的「已注册」当场从 2 掉回 1。
/// 教训：抽成纯函数只是第一步，还得有一条真的走调用方的断言。
///
/// 负控（曾真实发红）：整群报告退回报 `targets`（已滤掉 disabled），
/// 报告写「项目总数（已注册） | 1」而注册表里明明有 2 个。
@Test
func testCmdReportGroupReportCountsDisabledAsRegistered(): Unit {
    let base = "/tmp/deepgit-regw-${nowMillis()}"
    let r1 = "${base}-a"
    let r2 = "${base}-b"
    let outPath = "${base}-out.md"
    let onePath = "${base}-one.md"
    ensureDir(r1)
    ensureDir(r2)
    for (r in [r1, r2]) {
        gitRun(r, ["init", "-b", "main"], false)
        writeFileAtomic("${r}/a.txt", "a")
        gitRun(r, ["-c", "user.name=t", "-c", "user.email=t@t", "add", "."], false)
        gitRun(r, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "i"], false)
    }
    enterTestHome(base)
    try {
        let (pa, _) = addProject(r1, "aa", ArrayList<String>(), "")
        let (_, _) = addProject(r2, "bb", ArrayList<String>(), "")
        // 手工停用（引擎没有 enable/disable 子命令，手改 registry 是既定用法）
        let reg0 = loadRegistry()
        for (e in reg0.projects) {
            if (e.id == pa.id) {
                e.disabled = true
            }
        }
        saveRegistry(reg0)

        // ---- 分支一：整群报告，必须报「已注册 2 / 已停用 1」 ----
        let code = cmdReport(ArrayList<String>(["--out", outPath]), CliContext(ArrayList<String>(["report"])))
        @Assert(code == 0)
        let md = readFileTextOr(outPath, "")
        @Assert(md.contains("| 项目总数（已注册） | 2 |"))
        @Assert(md.contains("其中已停用（不参与统计） | 1"))

        // ---- 分支二：单项目报告，「总数」本来就该是 1 ----
        // 这条同样重要：修整群的时候很容易顺手把 reg.projects 到处传，
        // 于是单项目报告也变成「共 2 个」。两个分支必须都钉住。
        let code1 = cmdReport(ArrayList<String>(["bb", "--out", onePath]), CliContext(ArrayList<String>(["report"])))
        @Assert(code1 == 0)
        let md1 = readFileTextOr(onePath, "")
        @Assert(md1.contains("| 项目总数（已注册） | 1 |"))
    } finally {
        exitTestHome()
        removePathIfExists(outPath)
        removePathIfExists(onePath)
        removePathIfExists(base)
        removePathIfExists(r1)
        removePathIfExists(r2)
    }
}

@Test
func testUnknownFlagsAreRejected(): Unit {
    // 旧实现里未知 flag 落进 positionals 后被无声丢弃：
    // `cambium status --bogus` 照常 exit 0，`--limti 5` 照常用默认 20 条。
    // 打错一个字母 = 「命令成功执行，但用的是默认值」，自动化里最难查的一类。
    // --host（本轮审查）：HTTP 层遗留死 flag，原先在白名单里被静默吞值 —— 现在删出名单，
    // 必须与真·未知 flag 同判据（exit 2 + 「未知 flag」）。
    // ⚠️ --port / --open 2027-01-02 起是 `cambium web` 的真实参数，不再是未知 flag
    // （web_test.cj 的 testWebCommandRejectsBadArgumentsBeforeBinding 覆盖它们的非法取值）。
    for (bad in ["--bogus", "--limti", "--dryrun", "--jsonn", "-z", "--host"]) {
        var threw = false
        try {
            validateKnownFlags(ArrayList<String>(["status", bad]))
        } catch (e: DgError) {
            threw = e.exitCode == 2
            @Assert(e.message.contains("未知 flag"))
        }
        @Assert(threw)
    }
    // --flag=value 形式只校验 flag 名
    validateKnownFlags(ArrayList<String>(["status", "--out=/tmp/x.md", "--name=NN"]))
    // 全部已知 flag 不得被误伤
    for (ok in KNOWN_FLAGS) {
        validateKnownFlags(ArrayList<String>(["status", ok]))
    }
    // 负数不是 flag
    validateKnownFlags(ArrayList<String>(["journal", "p", "--limit", "-5"]))
    // 普通位置参数不是 flag
    validateKnownFlags(ArrayList<String>(["status", "myproj", "/some/path"]))
    // -- 之后是字面量，不校验
    validateKnownFlags(ArrayList<String>(["status", "--", "--bogus"]))
}

@Test
func testBackupManifestRoundTripsAndSurvivesPruning(): Unit {
    // 备份目录名是 file.replace("/", "_")，映射不可逆：docs/AGENTS.md → docs_AGENTS.md，
    // 而合法文件名里本来也可以带下划线。verify 若靠目录名反推就会找错文件 ——
    // 找不到时会被静默跳过，或被误报成「文档已被删除」。
    let dir = "/tmp/deepgit-manifest-${nowMillis()}"
    ensureDir(dir)
    writeBackupManifest(dir, "docs/AGENTS.md")
    @Assert(readBackupManifest(dir) == "docs/AGENTS.md")

    // 清单不能被当成「最旧的备份」修剪掉：点号开头的名字排序最靠前
    for (i in 0..5) {
        writeFileAtomic("${dir}/20260101-00000${i}-AGENTS.md", "x")
    }
    pruneBackups(dir, 2)
    @Assert(listDir(dir).size == 3)          // 2 份备份 + 1 份清单
    @Assert(readBackupManifest(dir) == "docs/AGENTS.md")
    @Assert(fileExists("${dir}/20260101-000004-AGENTS.md"))

    // 老备份没有清单时返回空串，调用方据此退回目录名反推
    let legacy = "${dir}-legacy"
    ensureDir(legacy)
    writeFileAtomic("${legacy}/20260101-000000-README.md", "x")
    @Assert(readBackupManifest(legacy).isEmpty())
    removePathIfExists(dir)
    removePathIfExists(legacy)
}

@Test
func testDashboardReturnsExitCodeOnBothJsonAndTextPaths(): Unit {
    // 回归：cmdDashboard 算好了守卫 dashRc，却只在 `if (ctx.json)` 分支里 return，
    // 纯文本路径一路走到 `return 0` 把守卫丢了 ——
    // 而纯文本恰恰是**人工使用的默认入口**。
    //
    // 实测（2 个已注册项目目录全部移走）：
    //   dashboard --json → exit 1 ✓
    //   dashboard         → exit 0 ✗ 谎报成功
    //   status / report / context 两条路径都正确报 1
    let base = "/tmp/deepgit-dashrc-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    let config = loadConfig()
    let reg = Registry()

    // 造两个「采集必然失败」的项目：路径指向从未存在过的目录
    reg.projects.add(goneEntryForDashboard("g1"))
    reg.projects.add(goneEntryForDashboard("g2"))

    // ⚠️ 必须落盘：cmdDashboard 内部走 loadRegistry() 读真实文件，
    // 局部变量 reg 它看不见 —— 只在内存里造 registry 会让断言跑在空表上。
    saveRegistry(reg)

    let dash = buildDashboard(reg.projects, config)
    let expected = groupExitCode(Json.intAt(Json.getOr(dash, "projects"), "total", -1),
                                 Json.intAt(Json.getOr(dash, "projects"), "listed", -1))
    // 前提：确实处于「全部采集失败」状态
    @Assert(expected == 1)

    // 两条路径必须给同一个码。
    // CliContext 只吃 args，json/quiet 由调用方设置 ——
    // 所以这里用可变字段而不是构造参数。
    let jsonCtx = CliContext(ArrayList<String>())
    jsonCtx.json = true
    jsonCtx.quiet = true      // 静默，避免测试输出污染
    @Assert(cmdDashboard(ArrayList<String>(), jsonCtx) == expected)

    let textCtx = CliContext(ArrayList<String>())
    textCtx.json = false
    textCtx.quiet = true
    @Assert(cmdDashboard(ArrayList<String>(), textCtx) == expected)

    exitTestHome()
    removePathIfExists(testHome)
    removePathIfExists(base)
}

/// 构造一个指向不存在路径的项目条目
private func goneEntryForDashboard(name: String): ProjectEntry {
    let gone = "/tmp/deepgit-nonexistent-${name}-${nowMillis()}"
    return ProjectEntry(projectIdFor(gone), name, gone, "git", "", nowIso(), ArrayList<String>(), false)
}

// 行为级回归：`cambium milestone reopen <项目> <名称> -q` 在「写入没生效」时
// 必须仍然告警。
//
// 原来的代码是：
//     if (!ctx.quiet) {
//         if (effective == status) { Log.ok("…→ open") } else { Log.warn("…生效状态仍是 done") }
//     }
// 两种结果被同一个 quiet 判断一起关掉了。于是：
//   1) reopen 写回 open，但同名 tag 还在 → milestoneProgress 按
//      「tag 达成即自动完成」算回 done
//   2) -q 下用户**什么都看不到**，退出码 0
// 3) 于是他以为里程碑重新打开了，实际还关着
// 这不是日志安静，是谎报结果 —— 比 #112 的「告警无处可去」更重一档：
// 那条至少还有 hook.log 可查，这条是当场骗人。
//
// 对照组：非 quiet 时打印 ok 而非 warn，--quiet 只该关掉 ok。
@Test
func testMilestoneReopenQuietStillWarnsWhenWriteDidNotTakeEffect(): Unit {
    let base = "/tmp/deepgit-mjq-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    let repo = base + "-repo"
    ensureDir(repo)
    gitRun(repo, ["init", "-b", "main"], false)
    writeFileAtomic(repo + "/a.txt", "a")
    gitRun(repo, ["add", "."], false)
    gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "feat: a"], false)
    // 提前打 tag —— 这正是「reopen 写回 open 却被算回 done」的前提
    gitRun(repo, ["tag", "v1.0"], false)

    let (p, _) = addProject(repo, "mjq-demo", ArrayList<String>(), "")
    let (m, created) = addMilestone(p.id, "v1.0", "首个版本", "", "v1.0")
    @Assert(created)
    // 前提确认：先真的标一次 done，这样 reopen 才有对比可写
    @Assert(setMilestoneStatus(p.id, m.name, "done"))
    @Assert(milestoneProgress(m, p.path, "").effectiveStatus == "done")

    let seen = ArrayList<String>()
    Log.setErrOut({ s => seen.add(s) })
    Log.setColor(false)

    // cmdMilestone 内部不会自己同步 Log —— Log.setQuiet 是在 main2 里做的。
    // 测试直接调命令，所以必须手动对齐 ctx.quiet，否则测的是
    // 「quiet=false 下有没有告警」而不是「quiet 下有没有告警」。
    // 这是本条最容易空转绿的地方。
    func runReopen(quiet: Bool): String {
        seen.clear()
        let ctx = CliContext(ArrayList<String>())
        ctx.json = false
        ctx.quiet = quiet
        Log.setQuiet(quiet)
        let rc = cmdMilestone(ArrayList<String>(["reopen", "mjq-demo", "v1.0"]), ctx)
        @Assert(rc == 0)                        // 两次都 exit 0 —— 问题不在退出码
        let sb = StringBuilder()
        for (s in seen) {
            sb.append(s)
            sb.append("\n")
        }
        return sb.toString()
    }

    let loudText = runReopen(false)
    // 前提：非 quiet 路径确实报了「未生效」告警。
    // 少了它，下面 quiet 路径的断言可能只是「本来就没话说」的空转绿。
    @Assert(loudText.contains("生效状态仍是"))
    @Assert(loudText.contains("! "))
    @Assert(!loudText.contains("→ open"))

    // 关键断言：quiet 下同样必须出声，且不得报成功口吻
    let quietText = runReopen(true)
    @Assert(quietText.contains("生效状态仍是"))
    @Assert(quietText.contains("! "))
    @Assert(!quietText.contains("→ open"))

    // 对照组：quiet 本身仍然生效（否则上面两条可能只是 Log 整体静音的假象）。
    // 叙述层必须被关掉 —— 证明 quiet 没被顺带关掉。
    seen.clear()
    Log.setQuiet(true)
    Log.ok("NARRATION-PROBE")
    var narration = StringBuilder()
    for (s in seen) {
        narration.append(s)
        narration.append("\n")
    }
    @Assert(!narration.toString().contains("NARRATION-PROBE"))

    Log.setQuiet(false)
    Log.setColor(true)
    Log.resetErrOut()
    exitTestHome()
    removePathIfExists(repo)
    removePathIfExists(deepgitPath(["store", p.id]))
    removePathIfExists(testHome)
    removePathIfExists(base)
}

@Test
func testVerifyJsonMustNotSubtractMissingTwice(): Unit {
    // 文档缺失那一支在 `checked += 1` **之前**就 continue 了，
    // 所以 missing 根本不在 checked 里。原来 JSON 路径算
    // `checked - undeterminedCount - missing`，减了第二次：
    //   checked=1、undetermined=0、missing=1 → passed=0
    // 而**同一命令的文本路径**算出 1，打印「✓ 校验通过：1 份」。
    // JSON 与文本自相矛盾。
    //
    // 后果比「数字不好看」严重：verified:false 配 note
    // 「暂无可校验的文档（需要先执行 moongit update）」会**直接诱导 agent
    // 重跑 update 覆盖用户文档** —— 而 README 其实刚刚逐字节校验通过。
    //
    // 审计给的原始场景：README.md 与 AGENTS.md 都跑过 update 生成备份，
    // 随后删掉 AGENTS.md → checked=1 / missing=1。
    let (passed, verified, note) = verifyOutcome(1, 0, 1, 0)
    // 核心：那一份 README 确实校验通过了，就该算通过
    @Assert(passed == 1)
    @Assert(verified)
    @Assert(note.isEmpty())
    // 且绝不能出现「先跑 update」那句 —— 它是诱导覆盖用户文档的元凶
    @Assert(!note.contains("cambium update"))

    // 真的什么都不可校验时，措辞必须把「先跑 update」说出来
    let (p0, v0, n0) = verifyOutcome(0, 0, 0, 0)
    @Assert(p0 == 0)
    @Assert(!v0)
    @Assert(n0.contains("cambium update"))

    // 「可校验的都缺失」与「什么都没有」必须分开 ——
    // 前者该去恢复文档，后者该先 update，处置完全不同
    let (p1, v1, n1) = verifyOutcome(0, 0, 3, 0)
    @Assert(p1 == 0)
    @Assert(!v1)
    @Assert(n1.contains("文档缺失"))
    @Assert(n1.contains("可从备份恢复"))
    @Assert(!n1.contains("需要先执行 cambium update"))

    // 无法判定不算通过
    let (p2, v2, n2) = verifyOutcome(2, 2, 0, 0)
    @Assert(p2 == 0)
    @Assert(!v2)
    @Assert(n2.contains("无法判定"))

    // 全部通过
    let (p3, v3, n3) = verifyOutcome(3, 0, 5, 0)
    @Assert(p3 == 3)
    @Assert(v3)
    @Assert(n3.isEmpty())
}

/// #195：`failures` 原来**根本没传进** verifyOutcome，于是
///   checked=1 / failures=1 / undetermined=0 / missing=0
/// → passed=1 → `verified: true`
/// 而同一份信封里 `failures: 1`、`documents[0].ok: false`、退出码 1。
/// 三个信号里两个说不通过、一个说通过。
///
/// 后果是实的：退出码当时是对的，所以**只有读 JSON 的消费方会被骗** ——
/// 脚本 / 客户端 / MCP 一律只看那个布尔。
/// 真实来源：引擎自己新建的 README.md 没有任何写入前快照（缺陷见
/// `testVerifyOnEngineCreatedDocumentReportsUndeterminedNotTampered`），
/// 而 verify 把元数据文件 `.owned` 当成备份去比对，得出「不一致」。
///
/// ⚠️ `checked` 大不能把失败洗成通过：checked=9 / failures=1 也必须
/// verified=false —— 否则「大部分通过」就成了漏看那一份的借口。
@Test
func testVerifiedMustBeFalseWheneverThereIsAnyFailure(): Unit {
    let (p1, v1, n1) = verifyOutcome(1, 0, 0, 1)
    @Assert(!v1)
    // 通过数要减掉失败的，否则「校验通过：1 份」会和 failures=1 并排出现
    @Assert(p1 == 0)
    @Assert(n1.contains("1 份文档"))

    // 大量通过 + 少量失败：一律不算通过
    let (p9, v9, n9) = verifyOutcome(9, 0, 0, 1)
    @Assert(!v9)
    @Assert(p9 == 8)
    @Assert(n9.contains("1 份文档"))

    // 失败 + 无法判定 + 缺失 三者同时存在：verified 仍是 false
    let (p2, v2, n2) = verifyOutcome(2, 1, 3, 1)
    @Assert(!v2)
    @Assert(p2 == 0)

    // 零失败时的行为不得被这次改动带偏
    let (p3, v3, n3) = verifyOutcome(3, 0, 0, 0)
    @Assert(v3)
    @Assert(p3 == 3)
    @Assert(n3.isEmpty())
    let (p4, v4, n4) = verifyOutcome(2, 2, 0, 0)
    @Assert(!v4)
    @Assert(n4.contains("无法判定"))
}

/// #195（第三处）：verify 的**文本出口与 JSON 出口不许各算一遍**。
///
/// 原来文本路径自己写了一遍 `passed = checked - undeterminedCount`，
/// 与 JSON 路径的 verifyOutcome 是两份实现，且同样不减 failures。
/// 同一个数字两处算法，漂移只是时间问题 —— #195 就是在 JSON 那侧漏的。
/// 收口后两侧共用 verifyOutcome，这条钉住那个收口。
@Test
func testVerifyTextPathMustShareTheSameOutcomeComputation(): Unit {
    let src = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    // 剥注释后再数：注释里为了说明历史必然提到这两处，别把它算进去
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (raw in src.split("\n")) {
        let (l, nb) = stripCjCommentEx(raw, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    // cmdVerify 整段
    let a = code.indexOf("func cmdVerify(")
    @Assert(a.isSome())
    let rest = code[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }

    // 1) 算 passed/verified 的地方只有一处：verifyOutcome 的调用点
    @Assert(body.contains("verifyOutcome("))
    // 2) 不许再出现手写的减法（两份算法必然漂移）
    @Assert(!body.contains("checked - undeterminedCount"))
    @Assert(!body.contains("checked - undetermined"))
    // 3) 文本路径与 JSON 路径都必须把 failures 传进去
    @Assert(body.contains("missing, failures)"))
}

/// #195（第四处）：备份目录里的元数据不是备份。收口在 latestRealBackup，
/// 这里钉住 cmdVerify 必须走那个接缝，而不是自己 listDir 一遍。
@Test
func testCmdVerifyMustUseLatestRealBackupSeam(): Unit {
    let src = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let a = src.indexOf("func cmdVerify(")
    @Assert(a.isSome())
    let rest = src[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }
    @Assert(body.contains("latestRealBackup("))
    // 直接对 listDir 取「字典序最大的那个」就是原缺陷的形状
    @Assert(!body.contains("b.name > latest.name"))
}

/// #195（第二处）：`verifyOutcome` 的 if 链**顺序与状态不对应**。
///
/// 原来 `checked == 0 && missing == 0` 排在 undetermined 之前，于是
/// 「一份文档无法判定（引擎新建、没有写入前快照）」会拿到
/// note「暂无可校验的文档（**需要先执行 moongit update**）」——
/// 而用户刚刚跑过 update，再跑一次不会有任何变化。
///
/// 那句 note 存在的目的就是诱导 agent 重跑 update，所以指错方向
/// 比不说更糟：它会把一份好文档再覆盖一遍，却什么都没修好。
/// 真实复现：注册一个只有 a.txt 的空仓库，跑一次 update 生成 README.md，
/// 再 verify ⇒ checked=0 / undetermined=1 / missing=0。
@Test
func testUndeterminedMustNotBeAdvisedToRerunUpdate(): Unit {
    let (p, v, n) = verifyOutcome(0, 1, 0, 0)
    @Assert(!v)
    @Assert(p == 0)
    // 处置方向必须说对：去弄快照，不是重跑 update
    @Assert(n.contains("无法判定"))
    @Assert(n.contains("写入前快照"))
    @Assert(!n.contains("需要先执行 cambium update"))

    // 真的什么都没有时，「先跑 update」才是对的处置 —— 不得被上一条带跑
    let (_, v0, n0) = verifyOutcome(0, 0, 0, 0)
    @Assert(!v0)
    @Assert(n0.contains("需要先执行 cambium update"))

    // 缺失的处置方向是「从备份恢复」，与上面两个都不同
    let (_, v2, n2) = verifyOutcome(0, 0, 2, 0)
    @Assert(!v2)
    @Assert(n2.contains("可从备份恢复"))
    @Assert(!n2.contains("需要先执行 cambium update"))
    @Assert(!n2.contains("写入前快照"))
}

@Test
func testWorkableTargetsNeverReportsSilenceAsSuccess(): Unit {
    // 「没有活可干」必须与「活干完了」在退出码上可区分。
    //
    // 旧实现在空注册表下静默 exit 0、stdout 全空：
    //   cambium update        → 无输出，exit 0
    //   cambium update --json → `[]`，exit 0
    //   cambium deep          → 无输出，exit 0
    // agent / CI 读到 exit 0 就认定「全部项目已是最新」，于是永远不去跑
    // scan / add，注册表就一直空着 —— 静默降级成事实性谎言。
    //
    // 关键约束：**读路径不受影响**。status / journal / list 在没有项目时
    // 必须继续给合法答案，把它们改成报错会直接打断客户端的解码契约。
    let base = "/tmp/deepgit-notargets-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        // 成因 1：注册表为空
        writeFileAtomic(deepgitPath(["registry.json"]), "{\"version\":1,\"projects\":[]}")
        var emptyMsg = ""
        try {
            requireWorkableTargets(ArrayList<ProjectEntry>())
        } catch (e: DgError) {
            emptyMsg = e.message
        }
        @Assert(emptyMsg.contains("尚未注册任何项目"))
        @Assert(emptyMsg.contains("scan") || emptyMsg.contains("add"))

        // 成因 2：项目都在但全部 disabled —— 原因不同，
        // 笼统说「尚未注册」会让用户白跑一遍 scan
        writeFileAtomic(deepgitPath(["registry.json"]),
            "{\"version\":1,\"projects\":[" +
            "{\"id\":\"p1\",\"name\":\"a\",\"path\":\"/tmp/a\",\"kind\":\"git\",\"disabled\":true}," +
            "{\"id\":\"p2\",\"name\":\"b\",\"path\":\"/tmp/b\",\"kind\":\"git\",\"disabled\":true}]}")
        var disabledMsg = ""
        try {
            requireWorkableTargets(ArrayList<ProjectEntry>())
        } catch (e: DgError) {
            disabledMsg = e.message
        }
        @Assert(disabledMsg.contains("2 个项目"))
        @Assert(disabledMsg.contains("disabled"))
        // ⚠️ 负控：不能建议一个不存在的子命令。
        // `disabled` 全代码只读不写，没有 enable/disable 子命令，
        // 说「运行 moongit enable」是「说错了」而非「没说」。
        @Assert(!disabledMsg.contains("cambium enable"))
        @Assert(!disabledMsg.contains("cambium disable"))

        // 有目标时必须完全放行 —— 显式点名被 disabled 的项目也要能跑
        let okList = ArrayList<ProjectEntry>()
        okList.add(ProjectEntry("p1", "a", "/tmp/a", "git", "", nowIso(), ArrayList<String>(), true))
        requireWorkableTargets(okList)
    } finally {
        exitTestHome()
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

@Test
func testDashboardLanguageTruncationSaysItsDenominator(): Unit {
    // dashboard 文本路径原先只打 6 种语言就收工，无分母、也不读 languagesTruncated。
    // 「上限当全量」这一族的第 14 处。同样的两层截断在 report.cj 里早就写对了，
    // 两份拷贝一份对一份错。
    let dash = Json.obj()
    let langs = ArrayList<JsonValue>()
    for (i in 0..10) {
        let l = Json.obj()
        Json.set(l, "language", Json.of("L${i}"))
        Json.set(l, "count", Json.of(i + 1))
        langs.add(l)
    }
    Json.set(dash, "languages", JArr(langs))

    // 方向 1：显示 6 / 共 10 → 必须写出分母
    let notes = dashboardLanguageNotes(dash, 6)
    @Assert(notes.size == 1)
    @Assert(notes[0].contains("共 10 种语言"))
    @Assert(notes[0].contains("仅列前 6 种"))

    // 方向 2：全部显示得下 → **不得**出现分母提示（否则是给用户的假建议）
    @Assert(dashboardLanguageNotes(dash, 10).isEmpty())
    @Assert(dashboardLanguageNotes(dash, 20).isEmpty())

    // 方向 3：languagesTruncated 是**独立**的第二层截断，
    // 之前文本路径完全没读，于是这个事实只在 --json 下可见
    Json.set(dash, "languagesTruncated", Json.of(true))
    let both = dashboardLanguageNotes(dash, 6)
    @Assert(both.size == 2)
    @Assert(both[1].contains("跟踪文件"))
    // 上限数字必须来自 kernel 的同一个常量，不能在这里再硬编码一遍
    @Assert(both[1].contains("${MAX_TRACKED_FILES}"))

    // 方向 4：一个语言都没有时彻底沉默
    let empty = Json.obj()
    Json.set(empty, "languages", JArr(ArrayList<JsonValue>()))
    @Assert(dashboardLanguageNotes(empty, 6).isEmpty())

    // 方向 5（缺陷 #187）：**采集失败**是第 3 层，与两层截断都不同。
    // 截断 = 看了留一部分；失败 = 压根没看成。
    // 少了它，失败的项目静默消失，而 languagesTruncated 仍是 false，
    // 等于反过来告诉读者「这份分布是完整的」。
    let fail = Json.obj()
    Json.set(fail, "languages", JArr(langs))
    Json.set(fail, "languagesTruncated", Json.of(false))   // ← 关键：截断标志是「正常」的
    Json.set(fail, "languagesFailed", Json.of(2))
    let reasons = ArrayList<JsonValue>()
    reasons.add(Json.of("git ls-files 失败：index 损坏"))
    Json.set(fail, "languagesFailedReasons", JArr(reasons))
    let fnotes = dashboardLanguageNotes(fail, 6)
    // 两条：分母（10 选 6）+ 采集失败。失败这条必须**独立**存在，
    // 少一条就意味着读者把剩下的 2 种语言当成了全量画像。
    @Assert(fnotes.size == 2)
    @Assert(fnotes[1].contains("2 个项目语言采集失败"))
    // 必须说清「不是这个项目群没有这些语言」，否则读者仍会照着旧数字下结论
    @Assert(fnotes[1].contains("不是"))
    // 原因示例要能读出来：reasons 是字符串**值**数组，用 strAt 会恒为空串
    @Assert(fnotes[1].contains("index 损坏"))

    // 方向 6：languagesFailed 缺键时按 0 处理，不得凭空造一条提示
    let noKey = Json.obj()
    Json.set(noKey, "languages", JArr(langs))
    @Assert(dashboardLanguageNotes(noKey, 6).size == 1)   // 只有分母那条
}

@Test
func testDashboardTextDisclosesListedCountAndStoreDegradation(): Unit {
    // 这两行文本曾经内联在 cmdDashboard 里，数据源侧测得再严也测不到它们：
    // 负控把 listed 换回 total、把 degraded 压成 false，测试照样全绿。
    // 判定必须落在能测的纯函数上 —— 这条就是那个纯函数的护栏。

    // 一、3 个注册项目、1 个路径失效：文本必须说「共 3 个（1 个读取失败）」
    let projs = Json.obj()
    Json.set(projs, "total", Json.of(2))       // 采集成功数
    Json.set(projs, "listed", Json.of(3))      // 注册表条数 —— 文本必须用这个
    Json.set(projs, "failed", Json.of(1))
    Json.set(projs, "active7d", Json.of(2))
    Json.set(projs, "active30d", Json.of(2))
    Json.set(projs, "dirty", Json.of(0))
    let line = dashboardProjectLine(projs, "zh")
    @Assert(line.contains("共 3 个"))
    @Assert(line.contains("1 个读取失败"))
    // 关键：不能出现「共 2 个」
    @Assert(!line.contains("共 2 个"))

    // 全部失败时也要说，不能沉默地报个 0
    let allBad = Json.obj()
    Json.set(allBad, "total", Json.of(0))
    Json.set(allBad, "listed", Json.of(4))
    Json.set(allBad, "failed", Json.of(4))
    let badLine = dashboardProjectLine(allBad, "zh")
    @Assert(badLine.contains("共 4 个"))
    @Assert(badLine.contains("4 个读取失败"))

    // 健康时不要制造噪音
    let clean = Json.obj()
    Json.set(clean, "total", Json.of(2))
    Json.set(clean, "listed", Json.of(2))
    Json.set(clean, "failed", Json.of(0))
    @Assert(!dashboardProjectLine(clean, "zh").contains("读取失败"))

    // 二、milestones.json 损坏：四个计数全是 0，但那不是「没有里程碑」
    let broken = Json.obj()
    Json.set(broken, "open", Json.of(0))
    Json.set(broken, "done", Json.of(0))
    Json.set(broken, "dropped", Json.of(0))
    Json.set(broken, "unknown", Json.of(0))
    Json.set(broken, "degraded", Json.of(true))
    Json.set(broken, "storeHealth", Json.of("corrupt"))
    Json.set(broken, "readCount", Json.of(0))
    let msLine = dashboardMilestoneLine(broken, "zh")
    @Assert(msLine.contains("读不出来"))
    @Assert(msLine.contains("不是「没有」"))
    @Assert(msLine.contains("corrupt"))

    // 健康时不得出现任何损坏告警
    let ok = Json.obj()
    Json.set(ok, "open", Json.of(1))
    Json.set(ok, "done", Json.of(0))
    Json.set(ok, "dropped", Json.of(0))
    Json.set(ok, "unknown", Json.of(0))
    @Assert(!dashboardMilestoneLine(ok, "zh").contains("读不出来"))

    // unknown（仓库读不出来）必须与 degraded（存储读不出来）分开说
    let both = Json.obj()
    Json.set(both, "open", Json.of(0))
    Json.set(both, "done", Json.of(0))
    Json.set(both, "dropped", Json.of(0))
    Json.set(both, "unknown", Json.of(2))
    Json.set(both, "degraded", Json.of(false))
    let bothLine = dashboardMilestoneLine(both, "zh")
    @Assert(bothLine.contains("无法核验 2"))
    @Assert(!bothLine.contains("milestones.json"))
}

@Test
func testOrphanedMilestonesAreNeverReportedAsNoMilestones(): Unit {
    // 里程碑是**用户手写**的数据。`remove` 一个项目之后，它的里程碑数据
    // 还在 milestones.json 里，但 projectId 已经对不上任何注册项目 ——
    // 而 milestone list 是按注册表遍历再按 id 过滤的，于是：
    //     milestone list → 「（无里程碑）」  exit 0
    //
    // 用户看到的是「我 remove 掉的项目，它的里程碑也没了」。
    // 实际是「还在，但每一条命令都看不见」。
    // 「列不出来」被说成「不存在」，正是本引擎最高发的那族缺陷。
    let base = "/tmp/deepgit-orphan-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    let repo = base + "-repo"
    try {
        ensureDir(repo)
        gitRun(repo, ["init", "-b", "main"], false)
        writeFileAtomic(repo + "/a.txt", "1")
        gitRun(repo, ["add", "."], false)
        gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "feat: x"], false)
        let (p, _) = addProject(repo, "orph", ArrayList<String>(), "")
        let (_, _) = addMilestone(p.id, "v1.0 重要里程碑", "", dateFromToday(30), "")

        // 前提：注册时列得出来
        var listedBefore: Int64 = 0
        for (pr in loadRegistry().projects) {
            listedBefore += milestonesOf(loadMilestones(), pr.id).size
        }
        @Assert(listedBefore == 1)

        // 取消注册 —— 数据必须仍在文件里（只是没人能列出它了）
        _ = removeProject("orph", false)
        let stillOnDisk = loadMilestones()
        @Assert(stillOnDisk.size == 1)
        @Assert(stillOnDisk[0].name == "v1.0 重要里程碑")

        // 核心：注册表里已经没有这个 id 了 ⇒ 任何按项目过滤的列法都给不出它
        var listedAfter: Int64 = 0
        for (pr in loadRegistry().projects) {
            listedAfter += milestonesOf(loadMilestones(), pr.id).size
        }
        @Assert(listedAfter == 0)
        // 读得到 1 条、列得出 0 条 —— 这个差值本身就是「列不出来」这个状态
        // 存在的证明，而「（无里程碑）」正是把它说成「不存在」的那句话。

        // 重新注册同一路径 → 立刻恢复显示（证明数据没丢，只是不可见）
        let (p2, _) = addProject(repo, "orph", ArrayList<String>(), "")
        @Assert(p2.id == p.id)     // id 由路径推导，必须一致
        @Assert(milestonesOf(loadMilestones(), p2.id).size == 1)
    } finally {
        exitTestHome()
        removePathIfExists(repo)
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

@Test
func testMilestoneEmptyStateDistinguishesOrphansFromNothing(): Unit {
    // 这是「（无里程碑）」那句话的唯一出口。判定必须可测 ——
    // 第一版把 orphans.isEmpty() 内联在渲染里，负控去掉它测试照样全绿。
    //
    // 三种「看起来都是 0」：
    //   存储坏 + 一条也没读到   → 必须说「一条也没读到」且 exit 1
    //   有条目但列不出来（孤儿） → **绝不能**说「无里程碑」
    //   文件里确实一条都没有     → 才可以说「（无里程碑）」
    let (line1, rc1) = milestoneEmptyState(0, 0, "ok", 0, "zh")
    @Assert(line1 == "（无里程碑）")
    @Assert(rc1 == 0)

    // 核心：孤儿存在时不能说「无里程碑」
    let (line2, rc2) = milestoneEmptyState(0, 1, "ok", 0, "zh")
    @Assert(!line2.contains("无里程碑"))
    @Assert(line2 == "")          // 什么都不打印，交给孤儿告警那一段
    @Assert(rc2 == 0)

    // 列得出条目时同样不是空态
    let (line3, _) = milestoneEmptyState(2, 0, "ok", 0, "zh")
    @Assert(line3 == "")

    // 存储坏：优先级最高，且退出码必须非零
    let (line4, rc4) = milestoneEmptyState(0, 0, "corrupt", 0, "zh")
    @Assert(line4.contains("一条也没读到"))
    @Assert(!line4.contains("（无里程碑）"))
    @Assert(rc4 == 1)
    // 存储坏 + 同时有孤儿：仍然是「读不出来」，不能说无里程碑
    let (line5, rc5) = milestoneEmptyState(0, 3, "corrupt", 0, "zh")
    @Assert(!line5.contains("（无里程碑）"))
    @Assert(rc5 == 1)
}

// #158 回归（一）：`cambium list` 不得采集停用项目。
//
// 真实故障：2 个项目，on2 手工置 disabled:true。
// 修之前 `list` 的输出是：
//     on2   git   /private/tmp/dg-scope/r2  暂无新变化
// —— 文本表格没有 disabled 这一列，停用项目顶着「暂无新变化」冒充健康项目，
// 用户完全看不出它已被停用；而那行 headline 是真的对 on2 跑了一串 git 子进程算出来的。
//
// 判别力来自这个对照：把停用项目的 path 指向一个**不存在**的目录。
//   修复后 → 「已停用（不采集）」（没去碰，所以碰不到）
//   修复前 → 「（读取失败：路径不存在…）」（去碰了，碰失败）
// 只断言「文案里有停用」是不够的，必须让它在「去碰了」的方向上会红。
@Test
func testListSkipsCollectionForDisabledProjects(): Unit {
    let cfg = Config.defaults()
    let missing = "/tmp/dg-definitely-missing-${nowMillis()}"

    // 停用 + 路径不存在：仍然必须是「已停用」，不能是「读取失败」
    let off = ProjectEntry("p_off", "off", missing, "git", "", nowIso(), ArrayList<String>(), true)
    let offLine = listRowHeadline(off, cfg)
    @Assert(offLine.contains("已停用"))
    @Assert(!offLine.contains("读取失败"))

    // 对照组：同样是路径不存在，但**启用** → 必须是「读取失败」。
    // 少了这条，上面的断言可能只是因为「这个路径在测试环境读不了」而恒真。
    let on = ProjectEntry("p_on", "on", missing, "git", "", nowIso(), ArrayList<String>(), false)
    @Assert(listRowHeadline(on, cfg).contains("读取失败"))
}

// #158 回归（二）：list 与 dashboard 的项目口径不同，必须两边都写明。
// list 报的是注册表（含停用），dashboard 报的是可处理项目（排除停用）——
// 数字不同是设计使然，但两边都沉默时用户无从判断谁错了。
@Test
func testListSummaryLineDisclosesDisabledCount(): Unit {
    // 无停用时不能凭空多出括号
    @Assert(listSummaryLine(2, 0, "zh") == "共 2 个项目。用 `cambium status <项目>` 看详情。")
    // 有停用时必须写明，并且写清是「不参与统计」——否则用户以为坏掉了
    let line = listSummaryLine(2, 1, "zh")
    @Assert(line.contains("共 2 个项目"))
    @Assert(line.contains("1 个已停用"))
    @Assert(line.contains("不参与统计"))
    // 全部停用也要照实说，不能变成「共 0 个」
    let all = listSummaryLine(1, 1, "zh")
    @Assert(all.contains("共 1 个项目"))
    @Assert(all.contains("1 个已停用"))
}

// #158 回归（三）：dashboard 里程碑行必须披露被筛掉和成孤儿的条目。
// 只过滤不披露的话，全停用场景下这行会变成「进行中 0 · 已达成 0 · 已放弃 0」，
// 用户读到的仍然是「一个里程碑都没有」—— 把「筛掉了」说成「没有」。
@Test
func testDashboardMilestoneLineDisclosesExcludedAndOrphaned(): Unit {
    let c = Json.obj()
    Json.set(c, "open", Json.of(1))
    Json.set(c, "done", Json.of(0))
    Json.set(c, "dropped", Json.of(0))
    Json.set(c, "unknown", Json.of(0))
    Json.set(c, "excludedDisabled", Json.of(2))
    Json.set(c, "orphaned", Json.of(1))
    let line = dashboardMilestoneLine(c, "zh")
    @Assert(line.contains("已停用项目的 2 条未计入"))
    @Assert(line.contains("1 条所属项目已不存在"))

    // 干净场景不能刷噪音
    let clean = Json.obj()
    Json.set(clean, "open", Json.of(3))
    Json.set(clean, "done", Json.of(0))
    Json.set(clean, "dropped", Json.of(0))
    Json.set(clean, "unknown", Json.of(0))
    Json.set(clean, "excludedDisabled", Json.of(0))
    Json.set(clean, "orphaned", Json.of(0))
    let cl = dashboardMilestoneLine(clean, "zh")
    @Assert(!cl.contains("已停用"))
    @Assert(!cl.contains("已不存在"))
    // 四种口径必须能同时出现，互不吞掉
    let all = Json.obj()
    Json.set(all, "open", Json.of(1))
    Json.set(all, "done", Json.of(0))
    Json.set(all, "dropped", Json.of(0))
    Json.set(all, "unknown", Json.of(4))
    Json.set(all, "degraded", Json.of(true))
    Json.set(all, "storeHealth", Json.of("corrupt"))
    Json.set(all, "readCount", Json.of(0))
    Json.set(all, "excludedDisabled", Json.of(1))
    Json.set(all, "orphaned", Json.of(1))
    let al = dashboardMilestoneLine(all, "zh")
    @Assert(al.contains("无法核验 4"))
    @Assert(al.contains("milestones.json"))
    @Assert(al.contains("已停用项目的 1 条未计入"))
    @Assert(al.contains("1 条所属项目已不存在"))
}

// #160 回归：全部里程碑挂在已停用项目上时，空态文案不能是「（无里程碑）」。
//
// 第一版把说明写成 `printOut(emptyLine)` 之外的一行 `Log.info`，
// 结果空态文案走 stdout、说明走 stderr，两个流顺序不可控。
// 实测输出：
//     （2 条里程碑属于已停用项目，未列出；…）   ← stderr，先 flush
//     （无里程碑）                              ← stdout
// 用户第一眼读到的仍然是那句谎报。修法是让判定自己产出一行确定文案。
//
// 判别力：这条必须精确命中「不能说无里程碑」。
// 负控 = 从 milestoneEmptyState 里删掉 excludedDisabled 那个分支。
@Test
func testMilestoneEmptyStateDistinguishesAllDisabledFromNone(): Unit {
    // 存储健康、读得到 0 条、孤儿 0 条、但有 1 条挂在停用项目上
    let (line, rc) = milestoneEmptyState(0, 0, "ok", 1, "zh")
    @Assert(!line.contains("无里程碑"))
    @Assert(line.contains("已停用"))
    @Assert(line.contains("1 条"))
    @Assert(rc == 0)          // 不是故障，只是被筛掉了

    // 真的什么都没有，才可以说「（无里程碑）」
    let (noneLine, noneRc) = milestoneEmptyState(0, 0, "ok", 0, "zh")
    @Assert(noneLine == "（无里程碑）")
    @Assert(noneRc == 0)

    // 存储坏优先级最高：即使同时有停用项目的条数，也必须说「一条也没读到」
    let (badLine, badRc) = milestoneEmptyState(0, 0, "corrupt", 2, "zh")
    @Assert(badLine.contains("一条也没读到"))
    @Assert(!badLine.contains("无里程碑"))
    @Assert(badRc == 1)

    // 孤儿优先于停用：孤儿段有自己的告警文案，空态不该抢话
    let (orphLine, _) = milestoneEmptyState(0, 1, "ok", 1, "zh")
    @Assert(orphLine == "")
}

// #160 负控补测：disabled 过滤必须在**可测的纯函数**上。
//
// 第一版只测 milestoneEmptyState（纯函数，但被喂的是手写的 excludedDisabled=1），
// NEGCTRL 把生产代码里的 `if (p.disabled) { continue }` 撤掉，测试照样全绿 ——
// 纯函数与生产路径之间没有任何联系。
//
// 第二版试图直接调 cmdMilestone 走生产路径，更糟：它的结果只走 stdout printOut，
// 单测捕获不到。
//
// 现在的形态：过滤/孤儿判定收敛成 milestoneListSelection 纯函数，
// cmdMilestone 真的调它，测试也真的测它。撤掉过滤 → 本条必须红。
@Test
func testMilestoneListSelectionExcludesDisabledAndSeparatesOrphans(): Unit {
    let on = ProjectEntry("p_on", "on", "/tmp/nope-on", "git", "", nowIso(), ArrayList<String>(), false)
    let off = ProjectEntry("p_off", "off", "/tmp/nope-off", "git", "", nowIso(), ArrayList<String>(), true)
    let mOn1 = Milestone("m1", "p_on", "启用1", "", "2027-01-01", "", "open", nowIso(), "")
    let mOn2 = Milestone("m2", "p_on", "启用2", "", "2027-02-01", "", "open", nowIso(), "")
    let mOff = Milestone("m3", "p_off", "停用项目", "", "2027-03-01", "", "open", nowIso(), "")
    let mGone = Milestone("m4", "p_gone", "孤儿", "", "2027-04-01", "", "open", nowIso(), "")
    let all = ArrayList<Milestone>([mOn1, mOn2, mOff, mGone])

    let sel = milestoneListSelection(ArrayList<ProjectEntry>([on, off]), all)

    // 只列启用项目的 2 条
    @Assert(sel.matched.size == 2)
    @Assert(sel.matched[0][1].name == "启用1")
    @Assert(sel.matched[1][1].name == "启用2")

    // 停用项目那条必须**按条数**排除，不是「一个项目算 1」
    @Assert(sel.excludedDisabled == 1)

    // ⚠️ 停用项目的 id 绝不能进孤儿：项目还在注册表里，只是 disabled。
    //    第一版修复漏了这一半，实测输出是「1 条里程碑指向已取消注册的项目」。
    @Assert(sel.orphans.size == 1)
    @Assert(sel.orphans[0].name == "孤儿")

    // 全部停用：matched 空、excludedDisabled 等于总条数、orphans 仍只算真孤儿
    let sel2 = milestoneListSelection(ArrayList<ProjectEntry>([ProjectEntry("p_on", "on", "/tmp/nope-on", "git", "", nowIso(), ArrayList<String>(), true), ProjectEntry("p_off", "off", "/tmp/nope-off", "git", "", nowIso(), ArrayList<String>(), true)]), all)
    @Assert(sel2.matched.isEmpty())
    @Assert(sel2.excludedDisabled == 3)      // 启用1 + 启用2 + 停用项目
    @Assert(sel2.orphans.size == 1)

    // 停用项目名下有多条时必须逐条计
    let mOff2 = Milestone("m5", "p_off", "停用项目2", "", "2027-05-01", "", "open", nowIso(), "")
    let sel3 = milestoneListSelection(
        ArrayList<ProjectEntry>([on, off]),
        ArrayList<Milestone>([mOn1, mOff, mOff2, mGone]),
    )
    @Assert(sel3.excludedDisabled == 2)
    @Assert(sel3.matched.size == 1)
}

// #162 回归：/api/docs 的 unreadable 类型必须与 CLI 一致，且 docsPayload 恒发 project。
//
// 审计实测（把 README.md 换成同名目录，使其存在但读不出）：
//     CLI : "unreadable": [ {"project":"x","unreadable":"README.md"} ]
//     HTTP: "unreadable": "README.md"        ← 裸字符串，类型都不同
// 按 CLI 契约写 for (x in payload.unreadable) 的客户端拿到 string，
// 会把每个字符当对象遍历 —— 直接抛异常。
//
// 根因是 HTTP 侧手写了第二份组装逻辑，没复用已经是纯函数的 docsPayload。
// 这里锁住纯函数本身；HTTP 路由是否真的调它，见端到端实测。
@Test
func testDocsPayloadUnreadableIsStructuredArrayNotString(): Unit {
    let base = "/tmp/dg_docspayload_${nowMillis()}"
    let testHome = "${base}/home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(base)
    gitRun(base, ["init", "-b", "main"], false)
    writeFileAtomic("${base}/README.md", "# ok\n")
    gitRun(base, ["add", "."], false)
    gitRun(base, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "init"], false)
    let (p, _) = addProject(base, "docsp", ArrayList<String>(), testHome)

    let payload = docsPayload(ArrayList<ProjectEntry>([p]), Config.defaults())
    // unreadable 必须是**数组**，不是字符串。这是 HTTP 侧崩客户端的直接原因。
    @Assert(Json.arrAt(payload, "unreadable").size == 0)
    @Assert(Json.has(payload, "unreadable"))
    @Assert(Json.has(payload, "project"))
    @Assert(Json.strAt(payload, "project", "") == "docsp")
    @Assert(Json.arrAt(payload, "docs").size >= 1)

    removePathIfExists(testHome)
    exitTestHome()
}


// #165 回归：scan 的默认深度与字段集必须两个出口一致。
//
// 实测（仓库在 root/a/b/c/d，4 层）：
//     修复前 CLI  → candidates=1
//     修复前 HTTP → {"found":0}      ← 谎报「这里没有项目」，事实是「没扫到那么深」
// 「把没扫完说成没有」与 truncated 那条注释同一族。
// 另外 HTTP 原来少 candidates / existing 两个字段，客户端无法展示候选路径、
// 也无法区分「找到 1 个但已存在」与「找到 1 个但一个都没加进去」。
@Test
func testScanDefaultDepthIsSharedByBothSurfaces(): Unit {
    // 一个常量，两个出口；HTTP 侧若再手写字面量，这条测不到 ——
    // 所以下面还断言 HTTP 路由确实用的是这个常量（见 http 包的对照测试）。
    @Assert(SCAN_DEFAULT_DEPTH == 4)
    // 必须是 4 而不是 2：仓库埋在 4 层时，2 扫不到
    @Assert(SCAN_DEFAULT_DEPTH >= 4)
}

@Test
func testScanResultJsonCarriesEveryFieldConsumersNeed(): Unit {
    let base = "/tmp/dg_scanjson_${nowMillis()}"
    ensureDir(base)
    gitRun(base, ["init", "-b", "main"], false)
    writeFileAtomic("${base}/a.txt", "a")
    gitRun(base, ["add", "."], false)
    gitRun(base, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "i"], false)
    let result = scanRoots(ArrayList<String>([base]), SCAN_DEFAULT_DEPTH, false)
    let o = scanResultJson(result, 1, 0)

    // 候选路径必须能拿到，客户端才能展示「发现这些，等你确认」
    @Assert(Json.has(o, "candidates"))
    @Assert(Json.arrAt(o, "candidates").size == result.candidates.size)
    @Assert(Json.has(o, "existing"))
    @Assert(Json.intAt(o, "existing", -1) == 0)
    @Assert(Json.has(o, "found"))
    @Assert(Json.intAt(o, "found", -1) == Json.arrAt(o, "candidates").size)
    @Assert(Json.has(o, "truncated"))
    @Assert(Json.has(o, "dirsVisited"))
    // found − added == existing，三者必须能对账
    @Assert(Json.intAt(o, "found", 0) - Json.intAt(o, "added", 0) == Json.intAt(o, "existing", -1))

    removePathIfExists(base)
}

// #175 回归：skill 教学包承诺的接入方式数量必须等于实际列出的条数。
//
// 负控（曾真实发红）：HTTP 服务端删除后，「三种接入方式」只剩 MCP + CLI 两条，
// 而标题里的「三种」是手写死的 —— agent 读到的是一个永远差一条的承诺。
// 现在标题由列表长度派生，所以这条测的是「派生真的生效」，不是「数字对不对」。
@Test
func testSkillMarkdownAccessMethodCountMatchesListedItems(): Unit {
    let md = skillMarkdown()
    var claimed = ""
    var listed: Int64 = 0
    var sawHeader = false
    for (line in md.split("\n")) {
        let t = line.trimAscii()
        if (t.contains("种接入方式")) {
            sawHeader = true
            // 标题行形如「## 2 种接入方式（按场景选）」，按空格切开取第 2 段
            let parts = t.split(" ")
            @Assert(parts.size >= 2)
            claimed = parts[1]
        } else if (sawHeader && t.size >= 3
                   && t[0] == 0x23u8 && t[1] == 0x23u8 && t[2] == 0x20u8) {
            // 撞到下一节标题就停，别把后面章节的编号也算进来
            break
        } else if (sawHeader && t.size >= 2
                   && t[0] >= 0x31u8 && t[0] <= 0x39u8 && t[1] == 0x2eu8) {
            listed += 1
        }
    }
    // 前提：一个编号都没列出来时 claimed == "0" 也会「通过」，不能就这么放过
    @Assert(sawHeader)
    @Assert(!claimed.isEmpty())
    // 必须是纯数字：写死成「三种」这类中文数字会让下面的 == 永远不成立
    for (b in claimed) {
        @Assert(b >= 0x30u8 && b <= 0x39u8)
    }
    @Assert(listed > 0)
    @Assert(claimed == listed.toString())
}

/// #179 回归：读不出来的目录必须与「没有项目」分开报告。
///
/// 负控（曾真实发红）：`listDir` 吞掉异常返回空数组，于是把某个子树
/// `chmod 000` 之后，`scan --json` 给出 `found=1, dirsVisited=3, truncated=false`，
/// stderr 零告警 —— 这组数与「这棵树里确实只有 1 个项目」结构完全同构。
/// 而 `dirsVisited=3` 还把那个根本没读到的目录算作「已访问」。
@Test
func testScanJsonAlwaysCarriesUnreadableAndCoverage(): Unit {
    let base = "/tmp/dg_scanunreadable_${nowMillis()}"
    ensureDir("${base}/ok-proj")
    gitRun("${base}/ok-proj", ["init", "-b", "main"], false)
    writeFileAtomic("${base}/ok-proj/a.txt", "a")
    gitRun("${base}/ok-proj", ["-c", "user.name=t", "-c", "user.email=t@t", "add", "."], false)
    gitRun("${base}/ok-proj", ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "i"], false)
    // 造一个读不出来的目录（chmod 000）。测完必须还原，否则删不掉。
    ensureDir("${base}/locked")
    // 仓颉 std 没有设置权限的 API（查过 core/file，无 setPermission/chmod），
    // 所以借引擎自带的 execCapture 调 /bin/chmod。
    _ = execCapture("/bin/chmod", ["000", "${base}/locked"], None, 5000)

    let result = scanRoots(ArrayList<String>([base]), SCAN_DEFAULT_DEPTH, false)
    let o = scanResultJson(result, 0, 0)
    // 还原权限，否则 removePathIfExists 也清不掉
    _ = execCapture("/bin/chmod", ["755", "${base}/locked"], None, 5000)

    // unreadable 必须**恒发**，哪怕是空数组
    @Assert(Json.has(o, "unreadable"))
    let unread = Json.arrAt(o, "unreadable")
    @Assert(unread.size == 1)
    // unreadable 里是**裸字符串**（不是对象），要用 asStr 取，不能用 strAt(o, key)
    match (Json.asStr(unread[0])) {
        case Some(path) => @Assert(path.contains("locked"))
        case None => @Assert(false)
    }

    // 覆盖程度：三种「没扫全」的成因一个都不能少（#197 加了 depthCapped）
    @Assert(scanCoverage(false, 0, false, "zh") == "完整")
    @Assert(scanCoverage(true, 0, false, "zh").contains("目录上限"))
    @Assert(scanCoverage(false, 1, false, "zh").contains("读不出来"))
    @Assert(scanCoverage(true, 1, false, "zh").contains("读不出来"))
    @Assert(scanCoverage(false, 0, true, "zh").contains("--depth"))

    // 全部可读时 unreadable 必须是空数组，而不是缺键
    let okResult = scanRoots(ArrayList<String>([base]), SCAN_DEFAULT_DEPTH, false)
    let okO = scanResultJson(okResult, 0, 0)
    @Assert(Json.has(okO, "unreadable"))
    @Assert(Json.arrAt(okO, "unreadable").size == 0)
    @Assert(scanCoverage(okResult.truncated, okResult.unreadable.size, okResult.depthCapped, "zh") == "完整")

    removePathIfExists(base)
}

/// #180 回归续：days == -1 不得被渲染成「逾期 1 天」。
///
/// 负控（曾真实发红，两种形态）：
///   修 isIsoDate 之前：不存在的日期被 clamp，`目标 2026-02-31（逾期 212 天）`
///   修 isIsoDate 之后：days 变成 -1，原来的 `else` 分支把它渲染成「逾期 1 天」
/// 假数字没了，假断言还在 —— 换了个形式继续骗人。
@Test
func testMilestoneLineNeverRendersMinusOneAsOneDayOverdue(): Unit {
    func line(status: String, date: String, days: Int64, overdue: Bool): String {
        let it = Json.obj()
        Json.set(it, "name", Json.of("vX"))
        Json.set(it, "projectName", Json.of("repo"))
        Json.set(it, "status", Json.of(status))
        Json.set(it, "targetDate", Json.of(date))
        Json.set(it, "daysToTarget", Json.of(days))
        Json.set(it, "commitsSince", Json.of(1))
        Json.set(it, "commitsSinceReadable", Json.of(true))
        Json.set(it, "tagReached", Json.of(false))
        Json.set(it, "overdue", Json.of(overdue))
        return milestoneLine(it, "zh")
    }
    // -1 必须说「算不出」，不许出现任何天数
    for (d in ["2026-02-31", "2026-13-01", "2026-01-32", "not-a-date"]) {
        let l = line("open", d, -1, false)
        @Assert(!l.contains("逾期 1 天"))
        @Assert(!l.contains("还剩 -1 天"))
        @Assert(l.contains("算不出"))
    }
    // 正常两档不能被这次改动带坏
    @Assert(line("open", "2027-06-01", 243, false).contains("还剩 243 天"))
    @Assert(line("open", "2020-01-01", -100, true).contains("逾期 100 天"))
    // 没设目标日期时不该冒出任何日期文案
    @Assert(!line("open", "", -1, false).contains("目标"))
}

/// #182 回归（文本侧）：counts.other > 0 时那行摘要必须说出来。
///
/// 负控（曾真实发红）：不披露的话这行与下面的列表自相矛盾 ——
/// 「里程碑：进行中 1 · 已达成 0 · 已放弃 0」而列表里有 2 条。
@Test
func testDashboardMilestoneLineDisclosesOtherStatus(): Unit {
    let c = Json.obj()
    Json.set(c, "open", Json.of(1))
    Json.set(c, "done", Json.of(0))
    Json.set(c, "dropped", Json.of(0))
    Json.set(c, "unknown", Json.of(0))
    Json.set(c, "other", Json.of(0))
    let clean = dashboardMilestoneLine(c, "zh")
    @Assert(!clean.contains("认不出来"))
    @Assert(!clean.contains("无法核验"))

    Json.set(c, "other", Json.of(1))
    let dirty = dashboardMilestoneLine(c, "zh")
    @Assert(dirty.contains("认不出来"))
    @Assert(dirty.contains("1"))
}

// ------------------------------ #196：位置参数不许被静默丢弃 ------------------------------

/// #196：「哪些位置参数变成了目标」正是缺陷本身，抽成 `namedTargets` 才测得到。
///
/// 原来 `cmdDocs` / `cmdRemove` 各写了一份 `targets.add(requireProject(refs[0]))`
/// —— 只取第一个，其余项目名静默丢弃，退出码还是 0。
@Test
func testNamedTargetsResolvesEveryGivenName(): Unit {
    let base = "/tmp/deepgit-namedt-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(deepgitHome())
    let a = base + "/alpha"
    let b = base + "/beta"
    ensureDir(a)
    ensureDir(b)
    let (_, okA) = addProject(a, "alpha", ArrayList<String>(), a)
    let (_, okB) = addProject(b, "beta", ArrayList<String>(), b)
    @Assert(okA && okB)

    // 两个名字 ⇒ 两个目标。原缺陷在这里只回一个。
    let both = namedTargets(ArrayList<String>(["alpha", "beta"]))
    @Assert(both.size == 2)
    @Assert(both[0].name == "alpha")
    @Assert(both[1].name == "beta")

    // 顺序必须与命令行一致：消费方靠顺序对应请求与结果
    let rev = namedTargets(ArrayList<String>(["beta", "alpha"]))
    @Assert(rev[0].name == "beta")
    @Assert(rev[1].name == "alpha")

    // 三个也一样
    let c = base + "/gamma"
    ensureDir(c)
    let (_, okC) = addProject(c, "gamma", ArrayList<String>(), c)
    @Assert(okC)
    @Assert(namedTargets(ArrayList<String>(["alpha", "beta", "gamma"])).size == 3)

    // 空名单 ⇒ 空目标（不是整个项目群 ——「全部」是另一条显式路径）
    @Assert(namedTargets(ArrayList<String>()).size == 0)

    // 名字不存在必须 NOT_FOUND，不能被静默跳过
    var threw = false
    try {
        let _ = namedTargets(ArrayList<String>(["alpha", "不存在的项目"]))
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 1)
    }
    @Assert(threw)

    exitTestHome()
    removePathIfExists(testHome)
    removePathIfExists(base)
}

/// #196 的有害那一半：`remove` 是**破坏性操作**，
/// 「要注销两个、只注销一个、还告诉我成功了」比不响应更糟 ——
/// 用户据此认为第二个也注销了，于是把它从自己的清单里划掉。
///
/// 断言**注册表的真实状态**而不是 stdout，所以走的是完整路径。
@Test
func testRemoveMustActuallyRemoveEveryNamedProject(): Unit {
    let base = "/tmp/deepgit-rmall-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(deepgitHome())
    for (n in ["p1", "p2", "p3"]) {
        let d = "${base}/${n}"
        ensureDir(d)
        let (_, ok) = addProject(d, n, ArrayList<String>(), d)
        @Assert(ok)
    }
    @Assert(loadRegistry().projects.size == 3)

    // 注销两个 ⇒ 注册表里必须真的少了两个
    let rc = cmdRemove(ArrayList<String>(["p1", "p2"]), CliContext(ArrayList<String>(["remove"])))
    @Assert(rc == 0)
    let left = loadRegistry().projects
    @Assert(left.size == 1)
    @Assert(left[0].name == "p3")

    exitTestHome()
    removePathIfExists(testHome)
    removePathIfExists(base)
}

/// 歧义引用上的 `remove` 必须一个都不注销。收紧前 `cambium remove vtes` 在 vtest / vtest2 并存时
/// 静默注销 vtest（弱引用「第一个命中即返回」）——破坏性操作落到用户没点名的项目上。
/// 断言注册表的真实状态与退出码：USAGE(2)，两个项目原样都在。
@Test
func testRemoveWithAmbiguousRefRemovesNothing(): Unit {
    let base = "/tmp/deepgit-amb-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(deepgitHome())
    for (n in ["vtest", "vtest2"]) {
        let d = "${base}/${n}"
        ensureDir(d)
        let (_, ok) = addProject(d, n, ArrayList<String>(), d)
        @Assert(ok)
    }
    @Assert(loadRegistry().projects.size == 2)

    var rc = 0
    var threw = false
    try {
        rc = cmdRemove(ArrayList<String>(["vtes"]), CliContext(ArrayList<String>(["remove"])))
    } catch (e: DgError) {
        threw = true
        rc = e.exitCode
        @Assert(e.code == "USAGE")
        // 报错要列出全部候选（两个名字都在），用户才知道补哪几个字符
        @Assert(e.msgText.contains("vtest") && e.msgText.contains("vtest2"))
    }
    // 歧义引用必须报错，不能返回 0
    @Assert(threw)
    @Assert(rc == 2)
    let left = loadRegistry().projects
    // 歧义引用上 remove 一个都不能注销
    @Assert(left.size == 2)

    // 写全名照旧精确命中：只注销点名的那个
    @Assert(cmdRemove(ArrayList<String>(["vtest2"]), CliContext(ArrayList<String>(["remove"]))) == 0)
    @Assert(loadRegistry().projects.size == 1)
    @Assert(loadRegistry().projects[0].name == "vtest")

    exitTestHome()
    removePathIfExists(testHome)
    removePathIfExists(base)
}

/// #196：`docs` 的多项目契约早就写在 docsPayload 里（有 project 键 = 单项目
/// envelope，键不在 = 多项目平铺），但从 CLI 上用项目名**永远走不到**那条分支。
/// 契约在、入口不在 —— 既有测试也就只测了纯函数，
/// 测不到「用户敲两个名字会发生什么」。
@Test
func testDocsWithTwoNamesMustReturnBothProjects(): Unit {
    let base = "/tmp/deepgit-docstwo-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(deepgitHome())
    for (n in ["alpha", "beta"]) {
        let d = "${base}/${n}"
        ensureDir(d)
        writeFileAtomic("${d}/README.md", "# ${n}\n")
        let (_, ok) = addProject(d, n, ArrayList<String>(), d)
        @Assert(ok)
    }

    // 两个名字 ⇒ 平铺形状（顶层**没有** project 键），每条自带 project
    let both = docsPayload(namedTargets(ArrayList<String>(["alpha", "beta"])), Config.defaults())
    @Assert(!Json.has(both, "project"))
    let owners = ArrayList<String>()
    for (d in Json.arrAt(both, "docs")) {
        owners.add(Json.strAt(d, "project", ""))
    }
    @Assert(owners.contains("alpha"))
    @Assert(owners.contains("beta"))

    // 一个名字 ⇒ 单项目 envelope，**形状不能变**（消费方按 project 键分流）
    let one = docsPayload(namedTargets(ArrayList<String>(["alpha"])), Config.defaults())
    @Assert(Json.strAt(one, "project", "") == "alpha")

    exitTestHome()
    removePathIfExists(testHome)
    removePathIfExists(base)
}

/// #196：元数固定的命令（add / milestone）多出来的位置参数必须报错。
/// 吞掉它等于把拼写错误变成一次「成功」——
/// `cambium add <路径> <名称>` 这种写法**一直**不生效（名字只认 `--name`），
/// 却打印「✓ 已注册」。本次审计里我自己就踩了两次。
@Test
func testFixedArityCommandsRejectExtraPositionals(): Unit {
    var threw = false
    try {
        rejectExtraPositionals("add", ArrayList<String>(["/p", "n1", "n2"]), 1)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threw)

    // 在上限之内不得报错
    var threw2 = false
    try {
        rejectExtraPositionals("milestone add", ArrayList<String>(["add", "alpha", "v1"]), 3)
    } catch (e: DgError) {
        threw2 = true
    }
    @Assert(!threw2)
}

/// #196 的结构守卫：这两条命令必须走共享接缝，不能再各写一份 refs[0]。
/// 「多份实现必然漂移」是本引擎栽得最多的一条（同不变量 43）。
///
/// ⚠️ 匹配前**必须剥注释** —— 这条 lint 第一次跑就假红了，
/// 因为 `cmdDocs` 里我写的解释性注释「原来这里是
/// `targets.add(requireProject(refs[0]))`」正好包含被禁的字符串。
/// 正控就是这么红的：解释缺陷的注释长得和缺陷一模一样。
@Test
func testMultiProjectCommandsMustNotHandRollRefs0(): Unit {
    let src = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    // 剥注释（复用唯一那份实现，见不变量 45）
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (raw in src.split("\n")) {
        let (l, nb) = stripCjCommentEx(raw, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    for (fn in ["cmdDocs", "cmdRemove"]) {
        let a = code.indexOf("func ${fn}(")
        @Assert(a.isSome())
        let rest = code[a.getOrThrow()..]
        let b = rest.indexOf("\nfunc ")
        let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }
        @Assert(body.contains("namedTargets("))
        // 原缺陷的形状：只把第一个 refs 变成目标
        @Assert(!body.contains("requireProject(refs[0])"))
    }
}

// ------------------------------ #197：scan 的「没看完」不许说成「没有」 ------------------------------

/// #197：`--depth` 太浅是「没扫全」，与「撞到目录上限」同族，
/// 而 `truncated` 只表达后者。原来的文本出口于是打印
/// 「未发现项目（已访问 3 个目录）」exit 0 —— 而仓库就在第 4 层。
///
/// 走真实的 scanRoots + 真实的目录树，不手搓 ScanResult：
/// 「深度不够所以没看完」这个前提正是缺陷的来源（同 #188）。
@Test
func testScanMustDiscloseThatItStoppedAtTheDepthLimit(): Unit {
    let base = "/tmp/deepgit-depthcap-${nowMillis()}"
    let repo = base + "/a/b/c/repo"
    ensureDir(repo)
    gitRun(repo, ["init", "-b", "main"], true)

    // 深度 2：仓库在第 4 层，看不见 —— 但必须说「没看完」
    let shallow = scanRoots(ArrayList<String>([base]), 2, false)
    @Assert(shallow.candidates.size == 0)
    @Assert(!shallow.truncated)          // 没撞目录上限
    @Assert(shallow.depthCapped)          // 撞的是深度上限
    @Assert(scanCoverage(shallow.truncated, shallow.unreadable.size, shallow.depthCapped, "zh").contains("--depth"))

    // 深度 5：看得见 ⇒ 找到，且**不得**说被截断
    let deep = scanRoots(ArrayList<String>([base]), 5, false)
    @Assert(deep.candidates.size == 1)
    @Assert(!deep.depthCapped)
    @Assert(scanCoverage(deep.truncated, deep.unreadable.size, deep.depthCapped, "zh") == "完整")

    // 叶子目录不算「被截断」：撞到深度上限时下面**确实没有子目录**
    // 就是真的看全了，置位 depthCapped 反而是谎报。
    let shallowRepo = scanRoots(ArrayList<String>([repo]), 1, false)
    @Assert(shallowRepo.candidates.size == 1)
    @Assert(!shallowRepo.depthCapped)

    removePathIfExists(base)
}

/// `depthCapped` 必须恒发（含 false），否则调用方分不清
/// 「没扫全」与「旧版本没这个字段」。
@Test
func testScanJsonAlwaysCarriesDepthCapped(): Unit {
    let base = "/tmp/deepgit-depthjson-${nowMillis()}"
    ensureDir(base)
    let r = scanRoots(ArrayList<String>([base]), 3, false)
    let o = scanResultJson(r, 0, 0)
    @Assert(Json.has(o, "depthCapped"))
    @Assert(!Json.boolAt(o, "depthCapped", true))
    // 有真备份式的对照：撞上限时必须为 true
    let repo = base + "/x/y/z"
    ensureDir(repo)
    gitRun(repo, ["init", "-b", "main"], true)
    let capped = scanRoots(ArrayList<String>([base]), 2, false)
    @Assert(Json.boolAt(scanResultJson(capped, 0, 0), "depthCapped", false))
    removePathIfExists(base)
}

/// `hasUnexploredSubdir` 的判定：叶子 / 有子目录 / 读不出来。
///
/// ⚠️ 读不出来必须返回 true（宁可说「可能没看完」）：
/// 用 `listDir` 会把读取异常吞成空数组 =「没有子目录」= 谎报成「看全了」——
/// 那是 #179 在 scan 深度这条路上的复发。
@Test
func testHasUnexploredSubdirDistinguishesLeafFromBranchFromUnreadable(): Unit {
    let base = "/tmp/deepgit-subdir-${nowMillis()}"
    ensureDir(base)
    let leaf = base + "/leaf"
    let branch = base + "/branch"
    ensureDir(leaf)
    ensureDir(branch)
    ensureDir(branch + "/child")
    @Assert(!hasUnexploredSubdir(leaf))
    @Assert(hasUnexploredSubdir(branch))
    // 不存在的目录：listDirChecked 返回 ok=true 空列表 ⇒ 没有子目录
    @Assert(!hasUnexploredSubdir(base + "/nope"))
    // 点开头的目录不算（与遍历本身保持一致）
    ensureDir(branch + "/.hidden")
    @Assert(!hasUnexploredSubdir(leaf))
    removePathIfExists(base)
}

/// #197：文本路径的**两个出口**（空结果早退 / 有结果收尾）必须共用同一个判定。
///
/// 原缺陷正是这个：两条路都只看 `truncated`，「深度上限」在两处都没接 ——
/// 于是「没看完」在两条路上都安静地变成了完整结论。
/// 同一个问题问两遍，两遍都答错。
@Test
func testScanTextExitsShareTheSameIncompletePredicate(): Unit {
    // 判定本身
    @Assert(!scanIncomplete(false, false))
    @Assert(scanIncomplete(true, false))
    @Assert(scanIncomplete(false, true))
    @Assert(scanIncomplete(true, true))

    // 两个出口都得问它。剥注释后再数 —— 注释里必然提到这两个成因。
    let src = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (raw in src.split("\n")) {
        let (l, nb) = stripCjCommentEx(raw, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    let a = code.indexOf("func cmdScan(")
    @Assert(a.isSome())
    let rest = code[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }
    let hits = body.split("scanIncomplete(result.truncated, result.depthCapped)").size - 1
    @Assert(hits == 2)
    // 不许再出现就地手写的版本
    @Assert(!body.contains("result.truncated || result.depthCapped"))
}

/// #197：`--depth` 小于 1 必须报错。
///
/// `--depth 0` 与 `--depth -1` 原来都被接受，扫一个目录就收工，
/// 打印「未发现项目（已访问 1 个目录）」exit 0 ——
/// 而「一个子目录都不看」永远不是想找仓库的人会提的要求。
/// 与 `journal --limit 0/-1`、`update.backupKeep < 0` 同一处置。
@Test
func testScanRejectsNonsensicalDepth(): Unit {
    for (bad in ["0", "-1", "-99"]) {
        var msg = ""
        var threw = false
        try {
            let _ = cmdScan(ArrayList<String>(["/tmp", "--depth", bad]), CliContext(ArrayList<String>(["scan"])))
        } catch (e: DgError) {
            threw = true
            msg = e.message
        }
        @Assert(threw)
        @Assert(msg.contains("--depth"))
    }
    // 合法值不得被这条守卫误伤
    var threw2 = false
    try {
        let _ = cmdScan(ArrayList<String>(["/definitely/not/here", "--depth", "1"]), CliContext(ArrayList<String>(["scan"])))
    } catch (e: DgError) {
        // 目录不存在是另一条错误（没扫描根），不是深度守卫
        threw2 = e.message.contains("--depth 至少为 1")
    }
    @Assert(!threw2)
}

// ------------------------------ #200：doctor 的自检结论不许是无依据的 ------------------------------

/// 「查了没有」与「没查」必须分开。原实现只有一个 Bool，
/// 于是目录读不出来时 doctor 报「临时残留：无」——
/// 而磁盘上那个 `.tmp` 就在那儿，它只是没读到。
@Test
func testLeftoverVerdictIsThreeStateNotTwo(): Unit {
    // 全查了，确实没有
    match (leftoverVerdict(0, 0)) {
        case LeftoverVerdict.Clean => ()
        case _ => @Assert(false)
    }
    // 全查了，确实有
    match (leftoverVerdict(3, 0)) {
        case LeftoverVerdict.Found(n) => @Assert(n == 3)
        case _ => @Assert(false)
    }
    // ⚠️ 关键：没查完就绝不能塌成 Clean，哪怕已查部分一个残留都没有。
    // 这一条正是缺陷 #200 的形状。
    match (leftoverVerdict(0, 2)) {
        case LeftoverVerdict.PartlyUnreadable(n, k) =>
            @Assert(n == 0)
            @Assert(k == 2)
        case _ => @Assert(false)
    }
    // 部分未检查 + 部分有残留：两个数都要带出去，不能只报一个
    match (leftoverVerdict(1, 3)) {
        case LeftoverVerdict.PartlyUnreadable(n, k) =>
            @Assert(n == 1)
            @Assert(k == 3)
        case _ => @Assert(false)
    }
}

/// 呈现层也不许把「未检查」写成「无」。这是缺陷原文照抄的那句谎话。
@Test
func testLeftoverTextNeverSaysNoneWhenUnchecked(): Unit {
    let none = ArrayList<String>()
    let unchecked = ArrayList<String>(["proj-a", "proj-b"])
    let some = ArrayList<String>(["proj-a/README.md.tmp-1-0"])

    let cleanText = leftoverResultText(leftoverVerdict(0, 0), "zh")
    @Assert(cleanText == "无")
    // en 分支不许再漏（M15 残留）：doctor 单元格原先硬编码中文
    @Assert(leftoverResultText(leftoverVerdict(0, 0), "en") == "none")

    let uncheckedText = leftoverResultText(leftoverVerdict(0, 2), "zh")
    @Assert(!uncheckedText.contains("无"))
    @Assert(uncheckedText.contains("未检查"))

    let detail = leftoverDetailText(leftoverVerdict(0, 2), none, unchecked, "zh")
    @Assert(!detail.contains("可安全删除"))    // 没找到就不许开删除处方
    @Assert(detail.contains("proj-a"))
    @Assert(detail.contains("没有检查过"))
    let detailEn = leftoverDetailText(leftoverVerdict(0, 2), none, unchecked, "en")
    @Assert(detailEn.contains("were not checked"))
    @Assert(detailEn.contains("proj-a"))

    let mixed = leftoverDetailText(leftoverVerdict(1, 2), some, unchecked, "zh")
    @Assert(mixed.contains("README.md.tmp-1-0"))   // 已查到的部分照常给
    @Assert(mixed.contains("没有检查过"))
    @Assert(leftoverResultText(leftoverVerdict(1, 2), "zh") == "1 个（另有 2 个项目未检查）")
    @Assert(leftoverResultText(leftoverVerdict(1, 2), "en") == "1 found (2 projects not checked)")
}

/// 真实文件系统：目录读不出来时必须进 unreadable 清单，而不是安静地报「没有」。
/// 走 `scanLeftovers` 这条生产路径，不直接调判据。
@Test
func testScanLeftoversSeparatesUnreadableFromEmpty(): Unit {
    let base = "/tmp/deepgit-leftover-${nowMillis()}"
    let clean = base + "/clean"
    let closed = base + "/closed"
    ensureDir(clean)
    ensureDir(closed)
    writeFileAtomic(clean + "/README.md", "# c")
    writeFileAtomic(closed + "/README.md", "# c")
    // 两个项目都真的留了 .tmp；closed 那个我们会看不见
    writeFileAtomic(clean + "/README.md.tmp-11-0", "junk")
    writeFileAtomic(closed + "/README.md.tmp-22-0", "junk")
    let ch = execCapture("chmod", ["000", closed], None, 8000)
    @Assert(ch.ok())

    let projects = ArrayList<ProjectEntry>()
    projects.add(ProjectEntry("p_clean", "clean", clean, "dir", "", nowIso(), ArrayList<String>(), false))
    projects.add(ProjectEntry("p_closed", "closed", closed, "dir", "", nowIso(), ArrayList<String>(), false))
    let (leftovers, unreadable) = scanLeftovers(projects)
    execCapture("chmod", ["755", closed], None, 8000)

    // 看得见的那个必须找到
    var sawClean = false
    for (l in leftovers) {
        if (l == "clean/README.md.tmp-11-0") {
            sawClean = true
        }
    }
    @Assert(sawClean)
    // 看不见的必须进 unreadable，且绝不能被算成「没有残留」
    @Assert(unreadable.size == 1)
    @Assert(unreadable[0] == "closed")
    // 仓颉枚举不支持 ==/!=，用 match 断言「不是 Clean」
    match (leftoverVerdict(Int64(leftovers.size), Int64(unreadable.size))) {
        case LeftoverVerdict.Clean => @Assert(false)
        case _ => ()
    }

    // 全部可读且干净时必须是 Clean（别把「正常」也染成「未检查」）
    let okDir = base + "/ok"
    ensureDir(okDir)
    writeFileAtomic(okDir + "/README.md", "# ok")
    let one = ArrayList<ProjectEntry>()
    one.add(ProjectEntry("p_ok", "ok", okDir, "dir", "", nowIso(), ArrayList<String>(), false))
    let (l2, u2) = scanLeftovers(one)
    @Assert(l2.isEmpty())
    @Assert(u2.isEmpty())
    match (leftoverVerdict(Int64(l2.size), Int64(u2.size))) {
        case LeftoverVerdict.Clean => ()
        case _ => @Assert(false)
    }
    removePathIfExists(base)
}

/// 源码 lint：doctor 那一行必须走三态接缝，不许再写回单 Bool 版本。
/// 剥注释后再匹配。
@Test
func __lintDoctorLeftoverRowMustUseTheThreeStateSeam(): Unit {
    let raw = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (r in raw.split("\n")) {
        let (l, nb) = stripCjCommentEx(r, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    // 用了接缝
    @Assert(code.contains("leftoverResultText(lv, lang)"))
    @Assert(code.contains("leftoverDetailText(lv, leftovers, unreadableProjects, lang)"))
    @Assert(code.contains("scanLeftovers(reg.projects)"))
    // 恒真条件不许回来：`size >= 0` 对 Int64 恒成立，等于什么都没判
    @Assert(!code.contains(".size >= 0"))
    // 托管文档名单只有一个来源（render.cj 的 DEEPGIT_MANAGED_DOCS），
    // 手抄副本会随名单演进而漂移。
    // ⚠️ needle 拼接：源码里不能出现完整 needle，否则这个 lint 匹配到自己。
    let handCopy = "\"README.md\", \"AGENTS.md\"" + ", \"AGENT.md\""
    @Assert(!code.contains(handCopy))
}

/// 键表与样例值表必须**成对**（#203 的后续）。
///
/// `configKnownKeys()` 里有键、而 `configKeySample()` 没登记样例值时，
/// 测试会红 —— 这是有意的：新键漏登记，测试就该拦，
/// 而不是让下一个加键的人自己猜这个键的合法值长什么样。
///
/// 同一个键在两张表里不一致（一张有、一张无）也红。
@Test
func testEveryKnownConfigKeyHasAValidSample(): Unit {
    for (k in configKnownKeys()) {
        let sample = configKeySample(k)
        @Assert(sample.isSome())
        // 样例值必须真的写得进去（这就是「合法」的定义，不是我们说了算）
        let cfg = Config.defaults()
        let _ = configSetValue(cfg, k, sample.getOrThrow())
        // 并且读得回来，且不是 null
        @Assert(Json.pretty(configGetValue(cfg, k)) != "null")
    }
    // 键表里的每个键都在样例值表里（反向）
    for (k in configKnownKeys()) {
        @Assert(configKeySample(k).isSome())
    }
    // ⚠️ 样例值表**不许**登记键表里没有的键。
    // 原来这条只检查了 4 个已知键「在键表里」，等于什么都没验 ——
    // 往样例值表里塞一个 `case "update.newKey"` 照样全绿（NC55-g 假绿现场）。
    // 真实危害是**漂移**：同一个键名写在两张表里，改名时忘了另一张。
    for (k in ["update.newKey", "server.port", "hooks.mode", "", "LANGUAGE"]) {
        @Assert(!configKnownKeys().contains(k))
        @Assert(configKeySample(k).isNone())
    }
    // 非法样例必须被拒（证明这张表真的在表达合法性，不只是「有个值」）
    var rejected = false
    try {
        let _ = configSetValue(Config.defaults(), "language", "fr")
    } catch (e: DgError) {
        rejected = true
    }
    @Assert(rejected)
}

/// `configSetValue` / `configGetValue` 的 case 分支必须**恰好**等于 `configKnownKeys()`。
///
/// ⚠️ 这是 #194 那个测试的加强版。原测试只保证「已知键读写都通」，
/// 但保证不了**反向**：某人在 `configSetValue` 里加了一个 case 却忘了加进
/// `configKnownKeys()`，于是
///     cambium config set update.newKey 5   →  ✓ 已设置
///     cambium config get update.newKey     →  ✗ 未知配置键
/// 写入口报成功、读入口说这个键不存在 —— 正是 #193 / #202 / #203 那一族。
/// 函数末尾的 `case _ => throw 未知配置键` 让这件事编译期无感，只能靠源码比对。
@Test
func __lintConfigKeyTableMatchesBothAccessors(): Unit {
    let raw = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (r in raw.split("\n")) {
        let (l, nb) = stripCjCommentEx(r, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()

    // 1) 键表字面量
    let ks = code.indexOf("return [\"language\"")
    @Assert(ks.isSome())
    let rest = code[ks.getOrThrow()..]
    let ke = rest.indexOf("]")
    @Assert(ke.isSome())
    let table = rest[0..ke.getOrThrow()]

    // 2) 两个访问器各自的 case 分支
    var setKeys = ArrayList<String>()
    var getKeys = ArrayList<String>()
    collectCaseKeys(code, "func configSetValue(", setKeys)
    collectCaseKeys(code, "func configGetValue(", getKeys)

    // 3) 三个集合必须两两相等
    @Assert(setKeys.size == getKeys.size)
    for (k in setKeys) {
        @Assert(getKeys.contains(k))
        @Assert(table.contains("\"" + k + "\""))
    }
    for (k in getKeys) {
        @Assert(setKeys.contains(k))
    }
    @Assert(setKeys.size == 4)
}

/// 抽出一个函数体里所有 `case "..."` 的键。⚠️ 靠 `\nfunc ` 切函数体，
/// 所以只处理仓颉这种「函数顶层顶格」的排版（本文件一直是这个风格）。
public func collectCaseKeys(code: String, header: String, acc: ArrayList<String>): Unit {
    let h = code.indexOf(header)
    if (h.isNone()) {
        return
    }
    let body = code[h.getOrThrow()..]
    let end = body.indexOf("\nfunc ")
    let seg = if (end.isSome()) { body[0..end.getOrThrow()] } else { body }
    for (line in seg.split("\n")) {
        let t = line.trimAscii()
        if (!t.startsWith("case \"")) {
            continue
        }
        let a = t.indexOf("\"")
        match (a) {
            case None => ()
            case Some(i) =>
                let tail = t[(i + 1)..]
                match (tail.indexOf("\"")) {
                    case None => ()
                    case Some(j) => acc.add(tail[0..j])
                }
        }
    }
}

// MARK: - 审查回归（audit-2026-10-09）：外壳层双语与语言链路

/// M15：English 模式下这些渲染函数必须真的给英文，不能仍然中文。
/// 原实现整段中文硬编码，`DEEPGIT_LANG=en` 时数据是英文、话术是中文。
@Test
func testChromeRenderersHonourEnglish(): Unit {
    let projs = Json.parse("{\"listed\":3,\"failed\":1,\"active7d\":2,\"active30d\":3,\"dirty\":1}").getOrThrow()
    let pl = dashboardProjectLine(projs, "en")
    @Assert(pl.contains("Projects:"))
    @Assert(pl.contains("unreadable"))
    @Assert(!pl.contains("项目群"))

    let counts = Json.parse("{\"open\":2,\"done\":1,\"dropped\":0,\"unknown\":1,\"other\":1,\"degraded\":true,\"storeHealth\":\"corrupt\",\"readCount\":0,\"excludedDisabled\":2,\"orphaned\":1}").getOrThrow()
    let ml = dashboardMilestoneLine(counts, "en")
    @Assert(ml.contains("Milestones:"))
    @Assert(ml.contains("unverifiable"))
    @Assert(ml.contains("does not mean none"))
    @Assert(!ml.contains("里程碑"))

    let (emptyEn, _) = milestoneEmptyState(0, 0, "ok", 0, "en")
    @Assert(emptyEn.contains("no milestones"))
    let (emptyZh, _) = milestoneEmptyState(0, 0, "ok", 0, "zh")
    @Assert(emptyZh.contains("无里程碑"))

    let ls = listSummaryLine(2, 1, "en")
    @Assert(ls.contains("2 projects"))
    @Assert(ls.contains("disabled"))
    @Assert(!ls.contains("个项目"))

    let cov = scanCoverage(true, 1, true, "en")
    @Assert(cov.contains("partial coverage"))
    @Assert(!cov.contains("部分覆盖"))
    // 中文键集一个都不许丢
    @Assert(!scanCoverage(true, 1, true, "zh").contains("partial coverage"))
}

/// L9：env 覆盖必须走同一份 language 判据。`DEEPGIT_LANG=fr` 原来被静默接受，
/// 而 isEnglish("fr") == false ⇒ 全输出中文且零提示。
@Test
func testEnvLanguageOverrideRejectsUnsupported(): Unit {
    setVariable("DEEPGIT_LANG", "fr")
    let cfg = applyEnvOverrides(Config.defaults())
    @Assert(cfg.language == "zh")     // 不接受引擎不会兑现的值
    setVariable("DEEPGIT_LANG", "en")
    @Assert(applyEnvOverrides(Config.defaults()).language == "en")
    setVariable("DEEPGIT_LANG", "")
}

/// skill 教学包必须覆盖全部 AI 能力面：图谱七件套、scene 画布契约、
/// 置信度 llm 出口、补丁三层工作流、词法级红线。skill 是 agent 的唯一
/// 入口文档——少写一条能力，agent 就少会一种用法（此前只点名了工具名，
/// skill graph：LLM 驱动图谱生成的独立 playbook 出口。
/// 三件事都在：两份交付物的步骤、回执语义（复用/重绘）、render check 的
/// 「绝不自愈」红线。它是客户端播种 agent 任务的单一来源——缺了任何一件，
/// LLM 就要靠猜命令形态，猜错一次就是一次全量重建。
@Test
func testSkillGraphWorkflowSurface(): Unit {
    let md = skillGraphWorkflow(false)
    // 两份交付物各自成章
    @Assert(md.contains("render/index.html"))
    @Assert(md.contains("render/arch.html"))
    // 三个 gen 步骤 + 渲染 + 探测全点名
    // 品牌升级后置信度的正名是 dendro：playbook 教的是正名，不是别名（skill 文本不许教旧名）
    for (cmd in ["index gen", "dendro gen", "arch gen",
                 "render index", "render arch", "render check"]) {
        @Assert(md.contains(cmd))
    }
    // 回执语义与红线
    @Assert(md.contains("复用"))
    @Assert(md.contains("重绘"))
    @Assert(md.contains("绝不自愈"))
    // 治理信号要报告（职责视图也在内）
    @Assert(md.contains("roleViolations"))
    // 架构交付物的多角度结构：五个角度逐一在册（结构/技术/健康/业务/行动）
    // ——这是 skill 的核心价值：告诉 LLM「从哪些角度做」，缺一个角度
    // 它就只会照命令跑一遍，交回一张没有解读的图。
    for (angle in ["模块分层", "职责视图", "依赖治理", "业务域解读", "风险与建议"]) {
        @Assert(md.contains(angle))
    }
    // 业务视角的诚实边界：命名推断必须标注，不许说成引擎算出的分组
    @Assert(md.contains("命名推断"))
    // 词法边界声明（两份交付物共用）
    @Assert(md.contains("词法"))
    // 英文表同构（en 是独立分支，五角度一一对应）
    let en = skillGraphWorkflow(true)
    @Assert(en.contains("render check"))
    @Assert(en.contains("NEVER heals"))
    @Assert(en.contains("Business reading"))
    @Assert(en.contains("Risks & actions"))
    // skillMarkdown 尾部携带同一章节（同一来源，不许手抄第二份）
    @Assert(skillMarkdown().contains("LLM 驱动的生成与多角度分析"))
}

/// 代码图谱与架构图必须是两个独立目标；代码图谱内部再分基础版与可选置信度评估包。
/// 负控：把 target / confidenceEvaluation 参数忽略，旧的全量 playbook 会让三条断言全部真红。
@Test
func testSkillGraphTargetsSeparateBasicEnhancedAndArchitecture(): Unit {
    let basic = skillGraphWorkflow(false, "codegraph", false)
    @Assert(basic.contains("index gen"))
    @Assert(basic.contains("render index"))
    @Assert(!basic.contains("dendro gen"))
    @Assert(!basic.contains("dendro delegate"))
    @Assert(!basic.contains("dendro patch"))
    @Assert(!basic.contains("--confidence"))

    let enhanced = skillGraphWorkflow(false, "codegraph", true)
    @Assert(enhanced.contains("index gen"))
    @Assert(enhanced.contains("dendro gen"))
    @Assert(enhanced.contains("dendro delegate"))
    @Assert(enhanced.contains("dendro patch"))
    @Assert(enhanced.contains("--confidence"))

    let architecture = skillGraphWorkflow(false, "architecture", false)
    @Assert(architecture.contains("arch gen"))
    @Assert(architecture.contains("render arch"))
    @Assert(!architecture.contains("index gen"))
    @Assert(!architecture.contains("dendro"))
    @Assert(!architecture.contains("delegate"))
    @Assert(!architecture.contains("patch"))
}

/// MCP 是工具契约的唯一来源；CLI manifest 必须覆盖 MCP 全集（另加 CLI 兼容名），
/// 不能各维护一份后悄悄漂移。负控：旧 agentToolsManifest 手抄清单会在这条真红。
@Test
func testAgentToolsManifestCoversMcpRegistry(): Unit {
    let mcpNames = HashSet<String>()
    for (t in Json.arrAt(mcpToolList(), "tools")) {
        mcpNames.add(Json.strAt(t, "name", ""))
    }
    let manifestNames = HashSet<String>()
    for (t in Json.arrAt(agentToolsManifest(), "tools")) {
        manifestNames.add(Json.strAt(t, "name", ""))
    }
    for (n in mcpNames) {
        @Assert(manifestNames.contains(n))
    }
}

/// capabilities 是客户端/外部 agent 的唯一探测入口：两个图目标、代码图谱两模式、公开索引与工具表都在。
@Test
func testAgentCapabilitiesSurface(): Unit {
    let c = agentCapabilities()
    @Assert(Json.strAt(c, "engine", "") == "cambium")
    @Assert(Json.boolAt(c, "indexPublic", false))
    let graph = Json.getOr(c, "graphFramework")
    @Assert(Json.strArrAt(graph, "targets").contains("codegraph"))
    @Assert(Json.strArrAt(graph, "targets").contains("architecture"))
    @Assert(Json.strArrAt(graph, "codegraphModes").contains("basic"))
    @Assert(Json.strArrAt(graph, "codegraphModes").contains("confidence-evaluation"))
    @Assert(Json.strArrAt(graph, "confidenceEvaluationBundle").contains("ocr"))
    @Assert(Json.arrAt(c, "tools").size >= 20)
    for (t in Json.arrAt(c, "tools")) {
        @Assert(!Json.boolAt(t, "deprecated", false))
    }
    @Assert(Json.arrAt(c, "deprecatedAliases").size >= 1)
}

/// playbook 与数据面互钉（同不变量 43 的口径：teaching 面与数据面各留一份
/// 必然漂移）。上一版实测抓到的真事故：
///   · 教 `graph arch <项目> --json` —— 而 arch 命令把裸 --json 当 HTML 输出，
///     LLM 照做会拿到一整页 HTML，五个角度的数据一个都读不到；
///   · 教 `warnings.cycles` —— 实际键是 `warnings.cycleEdges`。
/// 两条都是「教了它一件做不到/读不到的事」，而且只要引擎改键名就会复发。
/// 这里把 playbook 引用的每个键与 archJson 的真实输出逐一对上。
@Test
func testSkillGraphWorkflowKeysExistInArchJson(): Unit {
    let md = skillGraphWorkflow(false)
    // 建一个最小仓库图（两个文件足够触发模块/角色网）
    let base = "/tmp/deepgit-skilldrift-${nowMillis()}"
    ensureDir(base)
    writeFileAtomic(base + "/ui_view.swift", "play")
    writeFileAtomic(base + "/svc_service.swift", "play")
    try {
        let j = archJson(buildArch(buildGraph(base)), false)
        // 顶层键：playbook 每个角度都点名了它们
        for (key in ["modules", "edges", "layers", "lanes",
                     "roles", "roleLanes", "roleEdges", "roleViolations",
                     "warnings", "drilldown"]) {
            @Assert(md.contains(key))                    // playbook 确实教了
            @Assert(Json.has(j, key))                    // 数据面确实有
        }
        // warnings 内部三键（角度 3 逐一点名）
        let w = Json.getOr(j, "warnings")
        for (key in ["violations", "cycleEdges", "violationPairs", "cycleModules"]) {
            @Assert(md.contains(key))
            @Assert(Json.has(w, key))
        }
        // 命令形态：arch 取数据必须 --format json（裸 --json 是 HTML）
        @Assert(md.contains("--format json"))
        @Assert(!md.contains("graph arch <项目> --json"))
        @Assert(!md.contains("graph arch <project> --json"))
        // 工具形态映射：render check 必须带 artifact（CLI 的参数序不同，
        // 少了 artifact 的工具调用调不到）
        @Assert(md.contains("target=check"))
        @Assert(md.contains("artifact"))
    } finally {
        removePathIfExists(base)
    }
}

/// 没有任何一条「怎么用」的配方）。
@Test
func testSkillMarkdownCoversFullCapabilitySurface(): Unit {
    let md = skillMarkdown()
    // 三层工作流的三件套全点名
    @Assert(md.contains("dendro_patch_confidence"))
    @Assert(md.contains("dendro_patch_merge"))
    @Assert(md.contains("Layer 2"))
    // 架构图出口：零依赖单文件交互图（scene 契约已随原生绘制退役）
    @Assert(md.contains("format=html"))
    // 置信度 llm 出口
    @Assert(md.contains("format=llm"))
    // 三层的 CLI 入口是 dendro patch（品牌升级后的正名；graph patchconf --patch 是旧名别名）
    @Assert(md.contains("dendro patch"))
    @Assert(md.contains("--patch <diff>"))
    // 词法级红线进红线节
    @Assert(md.contains("词法级候选"))
}

/// skill 教学包的工具清单必须与 MCP 工具表对账（本轮审查 L2）。
///
/// 原来清单是手抄副本：标题硬写「23 个」而正文实际只枚举 22 个（缺
/// get_group_context）—— 第二份副本必然漂移（不变量 26/43 同族）。
/// 现在正文由 mcpToolList() 派生（skillToolSection），这条测试双向钉住：
///   · 标题数字 == mcpToolList 名字数（数字跟着单一来源走）
///   · 正文枚举的名字集合 == mcpToolList 名字集合（不多、不少）
///   · 分组数 == 实际渲染的组行数
/// 必须解析 skillMarkdown() 全文：测派生辅助函数测不到「skillMarkdown 真的用了它」。
@Test
func testSkillMarkdownToolListMatchesMcpToolList(): Unit {
    let md = skillMarkdown()
    // —— 从 mcpToolList 提取名字集合（唯一来源）——
    let mcpNames = HashSet<String>()
    for (t in Json.arrAt(mcpToolList(), "tools")) {
        mcpNames.add(Json.strAt(t, "name", ""))
    }
    // 前提：工具表为空时下面全部断言会空转成绿，必须先证明有东西可对账
    @Assert(mcpNames.size >= 20)

    // —— 解析 skill 文本：标题行 + 其后的组行 ——
    var claimedCount: Int64 = -1
    var claimedGroups: Int64 = -1
    let groupLines = ArrayList<String>()
    var inSection = false
    for (line in md.split("\n")) {
        if (!inSection && line.contains("工具（") && line.contains("个，分") && line.contains("组）：")) {
            inSection = true
            // 行形如「工具（23 个，分 3 组）：」，按空格切出数字段
            let parts = line.trimAscii().split(" ")
            @Assert(parts.size >= 4)
            claimedCount = Int64.parse(parts[0][9..])   // 掐掉前缀「工具（」（9 字节，ASCII 边界安全）
            claimedGroups = Int64.parse(parts[2])
            continue
        }
        if (inSection) {
            if (line.startsWith("   - ")) {
                groupLines.add(line)
            } else {
                break   // 组行结束，别把后面章节的内容也算进来
            }
        }
    }
    @Assert(claimedCount > 0)      // 没找到标题 = 解析器坏了，不许静默通过
    @Assert(claimedGroups > 0)
    @Assert(groupLines.size > 0)

    // —— 从组行解析工具名 token（剥组名前缀与全角注解，只留 a-z/_ 名字）——
    let listed = HashSet<String>()
    for (g in groupLines) {
        let body = match (g.indexOf("：")) {
            case Some(i) => g[(i + 3)..]   // 全角冒号 3 字节；组名是中文不含分隔符
            case None => g
        }
        for (arrowPart in body.split("→")) {
            for (seg in arrowPart.split(" / ")) {
                var tok = seg.trimAscii()
                let cut = tok.indexOf("（")   // 剥全角注解
                if (cut.isSome()) {
                    tok = tok[0..cut.getOrThrow()]
                }
                var legal = tok.size > 0
                for (b in tok) {
                    if (!((b >= 0x61u8 && b <= 0x7au8) || b == 0x5fu8)) {
                        legal = false
                        break
                    }
                }
                if (legal) {
                    listed.add(tok)
                }
            }
        }
    }
    // 双向包含：mcpToolList 里每一个都必须出现在教学包（防漏，如 get_group_context），
    // 教学包里出现的每一个都必须真实存在（防幻觉名字）。
    for (n in mcpNames) {
        @Assert(listed.contains(n))
    }
    for (n in listed) {
        @Assert(mcpNames.contains(n))
    }
    @Assert(claimedCount == mcpNames.size)
    @Assert(claimedGroups == groupLines.size)
}

/// graph tree 的 `--depth` 必须与 scan 同判据：小于 1 直接 usage 报错（本轮审查 L3）。
///
/// #197 在 scan 上修过同一个 flag（0/-1 静默接受 → 一句误导性的「未发现项目」
/// exit 0），而 graph tree 的解析是另一份拷贝，当时漏了 —— 同一 flag 两种判据。
/// 必须走真实 cmdGraph：错的是命令入口的校验位置，不是 Int64.parse 本身。
@Test
func testGraphTreeRejectsNonsensicalDepth(): Unit {
    let base = "/tmp/deepgit-gtree-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    ensureDir(base)
    gitRun(base, ["init", "-b", "main"], false)
    writeFileAtomic(base + "/a.cj", "package demo\npublic func hello(): Int64 { return 1 }\n")
    gitRun(base, ["add", "."], false)
    gitRun(base, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], false)
    let (_, _) = addProject(base, "gtree-demo", ArrayList<String>(), "")
    let pid = projectIdFor(base)

    for (bad in ["0", "-1", "-99"]) {
        var threw = false
        var code: Int64 = -1
        var msg = ""
        try {
            let _ = cmdGraph(ArrayList<String>(["tree", "gtree-demo", "--depth", bad, "--format", "text"]),
                CliContext(ArrayList<String>(["graph"])))
        } catch (e: DgError) {
            threw = true
            code = e.exitCode
            msg = e.message
        }
        @Assert(threw)
        @Assert(code == 2)          // usage 报错，与 scan 的处置同一退出码
        @Assert(msg.contains("--depth"))
    }
    // 合法深度不得被守卫误伤（--format text 保持输出轻量）
    let rc = cmdGraph(ArrayList<String>(["tree", "gtree-demo", "--depth", "1", "--format", "text"]),
        CliContext(ArrayList<String>(["graph"])))
    @Assert(rc == 0)

    removePathIfExists(base)
    removePathIfExists(deepgitPath(["store", pid]))
    exitTestHome()
    removePathIfExists(testHome)
}

// ------------------------------ 本轮审查：位置参数不许静默蒸发（#196 同族） ------------------------------

/// graph symbol/impact 与 tools 的多余位置参数必须报 usage（exit 2）。
///
/// resolveGraphProject 原来只设下限不设上限：`graph symbol alpha foo extra`
/// 的 extra 蒸发、rc=0；cmdTools 干脆不吃参数也不查 —— `tools foo` 同样蒸发。
/// 元数固定 ⇒ rejectExtraPositionals 处置（对齐 #196/#197）。
/// 元数错误必须在项目查找**之前**报出：拼错参数与项目不存在是两种错，
/// 前者是 usage(2)、后者是 NOT_FOUND(1)。
@Test
func testGraphSymbolAndToolsRejectExtraPositionals(): Unit {
    let base = "/tmp/deepgit-gextra-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        // graph symbol：项目 + 符号 + 多余（项目名不需要真的存在 —— 元数错先于查找）
        for (sub in ["symbol", "impact"]) {
            var threw = false
            var code: Int64 = -1
            var msg = ""
            try {
                let _ = cmdGraph(ArrayList<String>([sub, "someproj", "someSymbol", "extra"]),
                    CliContext(ArrayList<String>(["graph"])))
            } catch (e: DgError) {
                threw = true
                code = e.exitCode
                msg = e.message
            }
            let want = "graph ${sub}"
            @Assert(threw)
            @Assert(code == 2)
            @Assert(msg.contains(want))
        }

        // tools：任何位置参数都多余
        var threwTools = false
        var codeTools: Int64 = -1
        try {
            let _ = cmdTools(ArrayList<String>(["extra"]), CliContext(ArrayList<String>(["tools"])))
        } catch (e: DgError) {
            threwTools = true
            codeTools = e.exitCode
        }
        @Assert(threwTools)
        @Assert(codeTools == 2)

        // 对照组：恰好 2 个位置参数（项目 + 符号）不该被元数守卫拦 ——
        // 项目不存在报 NOT_FOUND(1)，与 usage(2) 是两种错，不许混同。
        var threwOk = false
        var codeOk: Int64 = -1
        try {
            let _ = cmdGraph(ArrayList<String>(["symbol", "someproj", "someSymbol"]),
                CliContext(ArrayList<String>(["graph"])))
        } catch (e: DgError) {
            threwOk = true
            codeOk = e.exitCode
        }
        @Assert(threwOk)
        @Assert(codeOk == 1)
    } finally {
        exitTestHome()
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 用法校验必须先于 buildGraph（本轮审查）：整图构建是 graph tree 在大仓库上
/// 最贵的开销，「--depth 0」这种一眼能判死的参数不该先付一遍构建代价再报错。
/// 「先构建了再报错」是**结构**属性（行为测试区分不了快慢路径），用源码 lint 钉住：
/// cmdGraph 里 parseGraphTreeDepth 的调用点必须出现在 buildGraph(p.path) 之前。
/// 行为侧（0/-1/abc 仍报 usage）由 testGraphTreeRejectsNonsensicalDepth 覆盖。
@Test
func __lintGraphTreeDepthIsValidatedBeforeBuildingGraph(): Unit {
    let raw = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (r in raw.split("\n")) {
        let (l, nb) = stripCjCommentEx(r, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    let a = code.indexOf("func cmdGraph(")
    @Assert(a.isSome())
    let rest = code[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }
    // 前提守卫（不变量 22）：两个锚点都得抓到，抓不到就说明接缝被改写/改名了，
    // 这条 lint 不许静默空转成绿。
    let parse = body.indexOf("parseGraphTreeDepth(args)")
    let build = body.indexOf("buildGraph(p.path)")
    @Assert(parse.isSome())
    @Assert(build.isSome())
    // 核心断言：校验先于构建
    @Assert(parse.getOrThrow() < build.getOrThrow())
    // 接缝本体还在（校验逻辑必须住在 parseGraphTreeDepth 里，不许内联回 tree 分支）
    @Assert(code.contains("func parseGraphTreeDepth("))
}

/// help 文本只许宣传真实存在的 flag（本轮审查）。
///
/// help 的 update 行一直写着 `--no-ai`，而 --no-ai 不在 KNOWN_FLAGS ——
/// 用户照 help 敲必 rc=2（src/ai 删除后的过期文档）。printHelp 直接 println，
/// 行为层抓不到 stdout，用源码 lint：printHelp 正文里出现的每个 `--flag`
/// 必须都在 KNOWN_FLAGS 里 —— 死 flag 写进 help、或 help 宣传未注册的 flag，都红。
@Test
func __lintHelpMustNotAdvertiseUnknownFlags(): Unit {
    let raw = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (r in raw.split("\n")) {
        let (l, nb) = stripCjCommentEx(r, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    let code = sb.toString()
    let a = code.indexOf("func printHelp()")
    @Assert(a.isSome())
    let rest = code[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    let body = if (b.isSome()) { rest[0..b.getOrThrow()] } else { rest }

    // 提取正文里所有 --flag 记号（记号是纯 ASCII，字节切片安全；
    // 中文破折号「——」是 U+2014，不是 0x2d，不会被误抓）
    let mentioned = HashSet<String>()
    var i: Int64 = 0
    let n = Int64(body.size)
    while (i < n - 1) {
        if (body[i] == 0x2du8 && body[i + 1] == 0x2du8) {
            var j = i + 2
            while (j < n) {
                let c = body[j]
                if ((c >= 0x61u8 && c <= 0x7au8) || (c >= 0x30u8 && c <= 0x39u8) || c == 0x2du8) {
                    j += 1
                } else {
                    break
                }
            }
            if (j > i + 2) {
                mentioned.add(body[i..j])
            }
            i = j
        } else {
            i += 1
        }
    }
    // 前提守卫（不变量 22）：提取器坏了/正文空了，下面全空转成绿 ——
    // 用三个长期稳定的 flag 证明提取真的在工作。
    @Assert(mentioned.contains("--json"))
    @Assert(mentioned.contains("--dry-run"))
    @Assert(mentioned.contains("--depth"))
    // 每个被宣传的 flag 必须真实存在
    for (f in mentioned) {
        @Assert(KNOWN_FLAGS.contains(f))
    }
}

// ------------------------------ graph db / confidence db ------------------------------

/// cli 包内的计数查询 helper（graph 包的 dbScalar 是包私有的；
/// COUNT 与 meta 数值列都走 columnInt）。
func dbCountCli(db: SqliteDb, sql: String): Int64 {
    let stOpt = db.prepare(sql)
    if (stOpt.isNone()) { return -1 }
    let st = stOpt.getOrThrow()
    if (!st.stepHasRow()) {
        st.finalize()
        return -1
    }
    let v = st.columnInt(0)
    st.finalize()
    return v
}

/// 造一个带「自由调用边 + 疑点」的沙箱项目：beta 调 alpha（边）、
/// beta 无人调（orphan 疑点）——graph db 与 confidence db 两条命令共用。
func dbCliFixtureProject(base: String, name: String): ProjectEntry {
    let repo = base + "/repo"
    ensureDir("${repo}/src")
    writeFileAtomic("${repo}/src/a.cj", """
package demo

public func alpha(s: String): String {
    return s
}

public func beta(): String {
    return alpha("x")
}
""")
    let (p, ok) = addProject(repo, name, ArrayList<String>(), "")
    @Assert(ok)
    return p
}

@Test
func testGraphDbCommandWritesSqliteFile(): Unit {
    let base = "/tmp/deepgit-graphdb-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "graphdb-demo")
        let dbPath = base + "/out.db"
        let ctx = CliContext(ArrayList<String>(["graph"]))
        let rc = cmdGraph(ArrayList<String>(["db", "graphdb-demo", "--out", dbPath]), ctx)
        @Assert(rc == 0)
        // 副作用：单文件 SQLite 真的落盘，且能只读重开、行数对得上
        @Assert(fileExists(dbPath))
        let ro = SqliteDb.openReadonly(dbPath)
        @Assert(ro.isSome())
        let db = ro.getOrThrow()
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM nodes") >= 2)
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM edges") >= 1)
        db.close()
        // 缺省路径语义：不传 --out 时落进度库（不变量 1：产物不进项目工作区）
        let defaultPath = deepgitPath(["store", p.id, "codegraph.db"])
        let rc2 = cmdGraph(ArrayList<String>(["db", "graphdb-demo"]), ctx)
        @Assert(rc2 == 0)
        @Assert(fileExists(defaultPath))
        // 项目工作区必须干净（progress 状态永不写进项目工作区）
        @Assert(!fileExists(p.path + "/codegraph.db"))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

@Test
func testConfidenceDbCommandWritesSqliteFile(): Unit {
    let base = "/tmp/deepgit-confdb-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "confdb-demo")
        let dbPath = base + "/out.db"
        let ctx = CliContext(ArrayList<String>(["confidence"]))
        let rc = cmdConfidence(ArrayList<String>(["db", "confdb-demo", "--out", dbPath]), ctx)
        @Assert(rc == 0)
        @Assert(fileExists(dbPath))
        let ro = SqliteDb.openReadonly(dbPath)
        @Assert(ro.isSome())
        let db = ro.getOrThrow()
        // beta 没人调 ⇒ 至少一条 orphan 疑点；score 是 0..100 的合法值
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM findings") >= 1)
        @Assert(dbCountCli(db, "SELECT value FROM meta WHERE key='score'") >= 0)
        @Assert(dbCountCli(db, "SELECT value FROM meta WHERE key='score'") <= 100)
        db.close()
        // 缺省路径同 graph db
        let rc2 = cmdConfidence(ArrayList<String>(["db", "confdb-demo"]), ctx)
        @Assert(rc2 == 0)
        @Assert(fileExists(deepgitPath(["store", p.id, "confidence.db"])))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 两个 --json 出口的形状守卫（构造与打印分离：stdout 在测试里捕获不到，
/// 键集断言只能落在构造函数上——与 journal/update 的既有处理一致）。
@Test
func testDbJsonPayloadShapesAreStable(): Unit {
    let g = graphDbResultJson("/tmp/x.db", 3, 2, 1)
    for (k in ["path", "nodes", "edges", "files"]) {
        @Assert(Json.has(g, k))
    }
    @Assert(Json.intAt(g, "nodes", -1) == 3)
    @Assert(Json.intAt(g, "edges", -1) == 2)
    @Assert(Json.intAt(g, "files", -1) == 1)
    let c = confidenceDbResultJson("/tmp/y.db", 5, 2, 3, 77)
    for (k in ["path", "findings", "dimensions", "files", "score"]) {
        @Assert(Json.has(c, k))
    }
    @Assert(Json.intAt(c, "findings", -1) == 5)
    @Assert(Json.intAt(c, "score", -1) == 77)
}

@Test
func testGraphDbUnknownProjectFailsLoudly(): Unit {
    let base = "/tmp/deepgit-graphdb-miss-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)
    let ctx = CliContext(ArrayList<String>(["graph"]))
    var threw = false
    try {
        cmdGraph(ArrayList<String>(["db", "__no_such_project__"]), ctx)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 1)
    }
    @Assert(threw)
    exitTestHome()
    removePathIfExists(base)
}

@Test
func testConfidenceDbUnknownProjectFailsLoudly(): Unit {
    let base = "/tmp/deepgit-confdb-miss-${nowMillis()}"
    ensureDir(base)
    enterTestHome(base)
    let ctx = CliContext(ArrayList<String>(["confidence"]))
    var threw = false
    try {
        cmdConfidence(ArrayList<String>(["db", "__no_such_project__"]), ctx)
    } catch (e: DgError) {
        threw = true
        @Assert(e.exitCode == 1)
    }
    @Assert(threw)
    exitTestHome()
    removePathIfExists(base)
}

// ------------------------------ 图能力重设计第一阶段：index / render / 骨架 ------------------------------

/// index gen 的两态与产物（走真实 cmdIndex）：
/// gen 首版 = 0 → db + index.json 落盘；update 新鲜跳过（不动任何文件）；
/// 源变化后重建 +1；--force 再重建 +1。overview/query 走 db 读路径。
@Test
func testIndexGenUpdateLifecycle(): Unit {
    let base = "/tmp/deepgit-idx-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "idx-demo")
        let ctx = CliContext(ArrayList<String>(["index"]))
        let store = deepgitPath(["store", p.id])
        let dbPath = store + "/codegraph.db"
        let jsonPath = store + "/index.json"

        // ── gen：首版（第 0 版）──
        @Assert(cmdIndex(ArrayList<String>(["gen", "idx-demo"]), ctx) == 0)
        @Assert(fileExists(dbPath))
        @Assert(fileExists(jsonPath))
        match (indexMetaRead(dbPath)) {
            case Some(m) =>
                @Assert(m.updateCount == 0)   // gen 首版 = 0
                @Assert(m.probe().isSome())
                @Assert(m.depth == 6)         // 默认 depth 进 store_meta
            case None => @Assert(false)
        }
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) =>
                // 渲染派生物的形状：持久化 payload 带全部域键
                @Assert(Json.has(pl, "functionGraph"))
                @Assert(Json.has(pl, "confidence"))
                @Assert(Json.has(pl, "graphModules"))
                @Assert(Json.has(pl, "probe"))
                @Assert(Json.intAt(pl, "updateCount", -1) == 0)
            case None => @Assert(false)
        }
        // db 行数与写入同源（nodes ≥ 2 / edges ≥ 1 / store_meta 5 键）
        let ro = SqliteDb.openReadonly(dbPath)
        @Assert(ro.isSome())
        let db = ro.getOrThrow()
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM nodes") >= 2)
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM edges") >= 1)
        @Assert(dbCountCli(db, "SELECT COUNT(*) FROM store_meta") == 5)
        db.close()

        // ── update：新鲜 → 跳过，不动任何文件 ──
        let jsonBefore = readFileTextOr(jsonPath, "")
        let dbBefore = readFileTextOr(dbPath, "§db§")   // 只探可读性，不比字节（sqlite 页内有序号）
        @Assert(cmdIndex(ArrayList<String>(["update", "idx-demo"]), ctx) == 0)
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.updateCount == 0)   // 版本没动
            case None => @Assert(false)
        }
        @Assert(readFileTextOr(jsonPath, "") == jsonBefore)   // index.json 逐字节未变

        // ── update：源变化 → 重建 +1 ──
        writeFileAtomic(base + "/repo/src/a.cj", """
package demo

public func alpha(s: String): String {
    return s
}

public func beta(): String {
    return alpha("x")
}

public func gamma(): String {
    return beta()
}
""")
        @Assert(cmdIndex(ArrayList<String>(["update", "idx-demo"]), ctx) == 0)
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.updateCount == 1)
            case None => @Assert(false)
        }
        @Assert(readFileTextOr(jsonPath, "") != jsonBefore)

        // ── update --force：源没变也重建 +1（显式要求）──
        @Assert(cmdIndex(ArrayList<String>(["update", "idx-demo", "--force"]), ctx) == 0)
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.updateCount == 2)
            case None => @Assert(false)
        }

        // ── overview：新鲜时不重建（④A 自愈只在过期时发生）──
        @Assert(cmdIndex(ArrayList<String>(["overview", "idx-demo"]), ctx) == 0)
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.updateCount == 2)
            case None => @Assert(false)
        }
        // overview 的 db 读路径（SQL 聚合）
        match (indexOverviewRead(dbPath)) {
            case Some(ov) =>
                @Assert(ov.nodes >= 3)
                @Assert(ov.edges >= 2)
                @Assert(ov.files == 1)
                @Assert(ov.byKind.size >= 1)
            case None => @Assert(false)
        }
        // db 被删 → overview 自愈重建（版本延续 +1）
        removePathIfExists(dbPath)
        @Assert(cmdIndex(ArrayList<String>(["overview", "idx-demo"]), ctx) == 0)
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.updateCount == 3)
            case None => @Assert(false)
        }

        // ── query：db 读路径的两态 ──
        match (indexQuerySymbol(dbPath, "alpha")) {
            case Some(q) =>
                @Assert(Json.arrAt(q, "defs").size == 1)
                @Assert(Json.arrAt(q, "callers").size >= 1)   // beta/gamma 调它
                @Assert(Json.has(q, "callees"))               // 恒发（空也发）
            case None => @Assert(false)
        }
        @Assert(indexQuerySymbol(dbPath, "__no_such_symbol__").isNone())
        match (indexQueryFile(dbPath, "src/a.cj")) {
            case Some(q) =>
                @Assert(Json.arrAt(q, "symbols").size >= 3)
                @Assert(Json.has(q, "calledBy"))
                @Assert(Json.has(q, "calls"))
            case None => @Assert(false)
        }
        @Assert(indexQueryFile(dbPath, "nope/never.cj").isNone())

        // 项目工作区必须干净（不变量 1：产物不进项目工作区）
        @Assert(!fileExists(p.path + "/index.json"))
        @Assert(!fileExists(p.path + "/codegraph.db"))
        @Assert(!fileExists(p.path + "/render"))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// render index 两态：首绘 → 改产物后再次 render 仍复用（不重写）→
/// 改 index.json 的 updateCount 触发重绘（产物被覆盖）；
/// --confidence 而 confidence.json 缺席 → 纯结构渲染 + 图例注明。
@Test
func testRenderIndexReuseAndRedrawStates(): Unit {
    let base = "/tmp/deepgit-ridx-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "ridx-demo")
        let ctx = CliContext(ArrayList<String>(["render"]))
        let store = deepgitPath(["store", p.id])
        let jsonPath = store + "/index.json"
        let htmlPath = store + "/render/index.html"

        @Assert(cmdIndex(ArrayList<String>(["gen", "ridx-demo"]), ctx) == 0)
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo"]), ctx) == 0)
        @Assert(fileExists(htmlPath))
        let htmlV0 = readFileTextOr(htmlPath, "")
        @Assert(htmlV0.contains("updateCount=0"))

        // 复用态：把产物改脏，再 render——复用意味着脏标记还在（没有重写）
        writeFileAtomic(htmlPath, htmlV0 + "<!-- DIRTY-MARKER -->")
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo"]), ctx) == 0)
        @Assert(readFileTextOr(htmlPath, "").contains("DIRTY-MARKER"))

        // 重绘态：改 index.json 的 updateCount（0 → 7）——复用判据是
        // index.json 自己的版本号，变了就必须重绘，脏标记被覆盖
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) =>
                Json.set(pl, "updateCount", Json.of(7))
                writeFileAtomic(jsonPath, Json.pretty(pl))
            case None => @Assert(false)
        }
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo"]), ctx) == 0)
        let htmlV7 = readFileTextOr(htmlPath, "")
        @Assert(!htmlV7.contains("DIRTY-MARKER"))
        @Assert(htmlV7.contains("updateCount=7"))
        // 重绘后再 render：复用（7 == 7）
        writeFileAtomic(htmlPath, htmlV7 + "<!-- DIRTY-2 -->")
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo"]), ctx) == 0)
        @Assert(readFileTextOr(htmlPath, "").contains("DIRTY-2"))

        // --confidence 而 confidence.json 缺席：重绘 + 图例注明（不编数据）
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo", "--confidence", "--force"]), ctx) == 0)
        let htmlConf = readFileTextOr(htmlPath, "")
        @Assert(htmlConf.contains("confMissing"))
        @Assert(htmlConf.contains("无置信度数据"))

        // --out 导出副本（复用态也导出）
        let outCopy = base + "/copy.html"
        @Assert(renderIndexCmd(ArrayList<String>(["ridx-demo", "--out", outCopy]), ctx) == 0)
        @Assert(readFileTextOr(outCopy, "").size > 0)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// render check：**只探测产物存在性**，绝不触发自愈重建——
/// GUI 仓库面板用它决定「显示打开按钮还是生成按钮」，调用发生在
/// 每次进详情页，若它会顺手重建 index，等于浏览界面变成分钟级。
/// 三件事：缺席 → exists=false；render 后 → exists=true；未知种类 → usage。
@Test
func testRenderCheckProbesExistenceWithoutHealing(): Unit {
    let base = "/tmp/deepgit-rchk-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "rchk-demo")
        let ctx = CliContext(ArrayList<String>(["render"]))
        let store = deepgitPath(["store", p.id])
        let htmlPath = store + "/render/index.html"

        // 缺席：check 不创建任何东西（路径不作数，文件必须不在）
        @Assert(cmdRender(ArrayList<String>(["check", "index", "rchk-demo"]), ctx) == 0)
        @Assert(!fileExists(htmlPath))
        @Assert(cmdRender(ArrayList<String>(["check", "arch", "rchk-demo"]), ctx) == 0)
        @Assert(!fileExists(store + "/render/arch.html"))

        // 生成后：exists 翻真（check 与产物文件是同一事实的两面）
        @Assert(cmdIndex(ArrayList<String>(["gen", "rchk-demo"]), ctx) == 0)
        @Assert(renderIndexCmd(ArrayList<String>(["rchk-demo"]), ctx) == 0)
        @Assert(cmdRender(ArrayList<String>(["check", "index", "rchk-demo"]), ctx) == 0)
        @Assert(fileExists(htmlPath))

        // 未知种类：usage（exit 2），不许静默当「不存在」
        func exitOf(f: () -> Int64): Int64 {
            var code: Int64 = -1
            try {
                let _ = f()
            } catch (e: DgError) {
                code = e.exitCode
            }
            return code
        }
        @Assert(exitOf({ => cmdRender(ArrayList<String>(["check", "svg", "rchk-demo"]), ctx) }) == 2)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 顶层命名空间形状：gen/update/query 已落地（链路见 testArchPipeline… /
/// testConfidenceGenQueryLifecycle），这里钉的是**用法面**——
/// 空参/未知子命令/无意义取值 = usage（exit 2）。
/// （骨架期的 NOT_IMPLEMENTED 断言已随实现显式推翻：第二阶段把
/// arch/confidence/render arch 落了地，那句「下一阶段实现」不再成立。）
@Test
func testTopLevelSkeletonsReportNextPhase(): Unit {
    let ctx = CliContext(ArrayList<String>(["arch"]))
    func exitOf(f: () -> Int64): Int64 {
        var code: Int64 = -1
        try {
            let _ = f()
        } catch (e: DgError) {
            code = e.exitCode
        }
        return code
    }
    // 命名空间形状：空参/未知子命令 = usage（exit 2）
    @Assert(exitOf({ => cmdArch(ArrayList<String>(), ctx) }) == 2)
    @Assert(exitOf({ => cmdArch(ArrayList<String>(["bogus"]), ctx) }) == 2)
    @Assert(exitOf({ => cmdConfidence(ArrayList<String>(), ctx) }) == 2)
    @Assert(exitOf({ => cmdRender(ArrayList<String>(), ctx) }) == 2)
    @Assert(exitOf({ => cmdRender(ArrayList<String>(["bogus"]), ctx) }) == 2)
    @Assert(exitOf({ => cmdIndex(ArrayList<String>(), ctx) }) == 2)
    @Assert(exitOf({ => cmdIndex(ArrayList<String>(["bogus"]), ctx) }) == 2)
    // index gen 的 --format 只认 json|tree（#197 同族：无意义取值报错不吞）
    @Assert(exitOf({ => indexGenCmd(ArrayList<String>(["proj", "--format", "html"]), ctx) }) == 2)
    // depth 下限沿用 graph tree 的同一判据
    @Assert(exitOf({ => indexGenCmd(ArrayList<String>(["proj", "--depth", "0"]), ctx) }) == 2)
    // arch gen 的 --format 只认 json|text
    @Assert(exitOf({ => archGenCmd(ArrayList<String>(["proj", "--format", "html"]), ctx) }) == 2)
    // confidence gen 的 --format 只认 text|json
    @Assert(exitOf({ => confidenceGenCmd(ArrayList<String>(["proj", "--format", "llm"]), ctx) }) == 2)
    // confidence query 的 --top 必须是正整数（0 / 负数 / 非整数都不吞）
    @Assert(exitOf({ => confidenceQueryCmd(ArrayList<String>(["proj", "--top", "0"]), ctx) }) == 2)
    @Assert(exitOf({ => confidenceQueryCmd(ArrayList<String>(["proj", "--top", "-3"]), ctx) }) == 2)
    @Assert(exitOf({ => confidenceQueryCmd(ArrayList<String>(["proj", "--top", "abc"]), ctx) }) == 2)
    @Assert(exitOf({ => confidenceQueryCmd(ArrayList<String>(["proj", "--weight", "xyz"]), ctx) }) == 2)
}

/// 旧 `graph *` 的迁移提示：行为不变，stderr 一行指路 cambium index。
/// stderr 出口是可注入的（Log.setErrOut）——这正是它存在的理由。
@Test
func testGraphCommandPrintsMigrationNoteOnStderr(): Unit {
    let base = "/tmp/deepgit-graphnote-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    let seen = ArrayList<String>()
    try {
        let _ = dbCliFixtureProject(base, "graphnote-demo")
        Log.setErrOut({ s => seen.add(s) })
        Log.setColor(false)
        let ctx = CliContext(ArrayList<String>(["graph"]))
        @Assert(cmdGraph(ArrayList<String>(["overview", "graphnote-demo"]), ctx) == 0)
        let sb = StringBuilder()
        for (s in seen) {
            sb.append(s)
            sb.append("\n")
        }
        let errText = sb.toString()
        // 前提守卫：出口真的捕到了东西（捕不到 = 注入坏了，下面全空转绿）
        @Assert(errText.size > 0)
        @Assert(errText.contains("cambium index"))
        Log.resetErrOut()
    } finally {
        Log.resetErrOut()
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 版本明话与探针变化摘要（纯函数构造器——stdout 在测试里捕获不到，
/// 形状断言落在构造函数上，与 journal/update 的既有处理一致）。
@Test
func testIndexVersionLabelAndProbeChangeText(): Unit {
    @Assert(indexVersionLabel(0).contains("首版"))
    @Assert(indexVersionLabel(0).contains("第 0 版"))
    @Assert(indexVersionLabel(3).contains("第 3 版"))
    @Assert(!indexVersionLabel(3).contains("首版"))
    let a = SourceProbe(1, 10, 100)
    let b = SourceProbe(2, 20, 200)
    let txt = indexProbeChangeText(Some(a), b)
    @Assert(txt.contains("files=1") && txt.contains("files=2"))
    @Assert(txt.contains("→"))
    let txtNoOld = indexProbeChangeText(None<SourceProbe>, b)
    @Assert(txtNoOld.contains("无旧记录"))
    // 英文侧出口（双语纪律：同一构造器两个语言面都要成立）
    setUiLanguage("en")
    @Assert(indexVersionLabel(0).contains("first version"))
    @Assert(indexVersionLabel(3).contains("version 3"))
    @Assert(indexProbeChangeText(None<SourceProbe>, b).contains("no previous record"))
    setUiLanguage("zh")
}

// ------------------------------ 图能力重设计第二阶段：arch 链路 / confidence 链路 ------------------------------

/// arch 链路夹具：util 与 cli 两个模块**互有引用**——
/// cli→util 是健康方向；util→cli 是分层违规，且两方向同在 ⇒ 同时构成环。
func archCliFixtureProject(base: String, name: String): ProjectEntry {
    let repo = base + "/repo"
    ensureDir("${repo}/src/util")
    ensureDir("${repo}/src/cli")
    writeFileAtomic("${repo}/src/util/text.cj", """
package demo.util

public class Text {
    public func trimAll(s: String): String {
        return s
    }

    public func attach(r: Runner): Bool {
        return r.go()
    }
}
""")
    writeFileAtomic("${repo}/src/cli/main.cj", """
package demo.cli

public class Runner {
    public func go(): Bool { return true }
}

public func start(t: Text): Int64 {
    return 1
}
""")
    let (p, ok) = addProject(repo, name, ArrayList<String>(), "")
    @Assert(ok)
    return p
}

/// 快照口径（2026-11-28 用户定）：架构图生成后不随源码变动重建——render arch 探针过期只如实上报
/// stale（回执恒发），产物逐字节不变、版本不动；重建只由用户手动（arch update / render arch --force）。
/// --force 是手动重建：载荷连 HTML 一起重算（只重绘 HTML 的话画出来的还是旧数据）。
/// 置信度与代码图谱仍随变动重构（indexEnsureFresh 探针自愈 + 客户端补生成快照），与架构图刻意不同。
@Test
func testArchRenderKeepsSnapshotUntilUserRefreshes(): Unit {
    let base = "/tmp/deepgit-archsnap-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = archCliFixtureProject(base, "arch-snap-demo")
        let ctx = CliContext(ArrayList<String>(["arch"]))
        let store = deepgitPath(["store", p.id])
        let jsonPath = store + "/arch.json"
        @Assert(cmdArch(ArrayList<String>(["gen", "arch-snap-demo"]), ctx) == 0)
        // 首绘
        let o1 = renderArchCore(p, false, "")
        @Assert(Json.boolAt(o1, "reused", true) == false)
        @Assert(Json.boolAt(o1, "stale", true) == false)
        @Assert(Json.intAt(o1, "updateCount", -1) == 0)
        let html1 = readFileTextOr(store + "/render/arch.html", "")
        // 源码变动（探针过期）：不重建——产物逐字节不变、版本不动、stale 如实上报
        writeFileAtomic("${p.path}/src/cli/late.cj", "package demo.cli\n\npublic func late(): Int64 { return 9 }\n")
        let o2 = renderArchCore(p, false, "")
        @Assert(Json.boolAt(o2, "reused", false) == true)
        @Assert(Json.boolAt(o2, "stale", false) == true)
        @Assert(Json.intAt(o2, "updateCount", -1) == 0)
        @Assert(readFileTextOr(store + "/render/arch.html", "") == html1)
        // query 同一口径：不自愈（selfHealed=false，读的是旧快照）
        let payload2 = Json.parse(readFileTextOr(jsonPath, "")).getOrThrow()
        let ov = archOverviewJson(p, payload2, false)
        @Assert(Json.boolAt(ov, "selfHealed", true) == false)
        // --force = 用户手动重建：载荷连 HTML 一起重算，stale 归零、版本 +1
        let o3 = renderArchCore(p, true, "")
        @Assert(Json.boolAt(o3, "reused", true) == false)
        @Assert(Json.boolAt(o3, "stale", true) == false)
        @Assert(Json.intAt(o3, "updateCount", -1) == 1)
        @Assert(readFileTextOr(store + "/render/arch.html", "") != html1)
        // 之后再来一次非 force：新鲜，stale=false
        let o4 = renderArchCore(p, false, "")
        @Assert(Json.boolAt(o4, "stale", true) == false)
        @Assert(Json.boolAt(o4, "reused", false) == true)
        // 复用时 --out 导出的就是那份旧产物的原文：判定与回执用的是同一份读入（旧产物只读一次，I.17），
        // 不是再读一遍磁盘——两份读入之间谁改了文件，回执也不该跟着变
        let html4 = readFileTextOr(store + "/render/arch.html", "")
        ensureDir(base + "-export")
        let outPath = base + "-export/arch.html"
        let o5 = renderArchCore(p, false, outPath)
        @Assert(Json.boolAt(o5, "reused", false) == true)
        @Assert(readFileTextOr(outPath, "") == html4)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 升级自愈：铺开批之前落盘的 arch.json（geo 里没有嵌入间距四个键）探针虽然一致，也按过期重建。
/// 不然引擎升级后已登记的项目一直复用旧载荷——模板升了、页面重绘了，图却还是定宽的一列
/// （实测抓到：隔离库里登记过的仓库升级后 render arch 仍读旧载荷，geo 没有 emb* 键）。
@Test
func testArchRenderRebuildsPayloadLackingEmbedGeometry(): Unit {
    let base = "/tmp/deepgit-archshape-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = archCliFixtureProject(base, "arch-shape-demo")
        let ctx = CliContext(ArrayList<String>(["arch"]))
        let rctx = CliContext(ArrayList<String>(["render"]))
        let store = deepgitPath(["store", p.id])
        let jsonPath = store + "/arch.json"
        let htmlPath = store + "/render/arch.html"
        @Assert(cmdArch(ArrayList<String>(["gen", "arch-shape-demo"]), ctx) == 0)
        // 把载荷改回铺开批之前的形状：geo 去掉四个 emb* 键，探针与其余内容原样
        let pl = Json.parse(readFileTextOr(jsonPath, "")).getOrThrow()
        let geo = Json.getOr(pl, "geo")
        for (k in ["embSlotW", "embPadV", "embLaneGap", "embSpread"]) {
            @Assert(Json.has(geo, k))          // 前提：新引擎写的载荷带嵌入间距
            Json.remove(geo, k)
        }
        writeFileAtomic(jsonPath, Json.pretty(pl))
        @Assert(Json.has(pl, "geo"))           // 旧形状：有 geo、没有嵌入间距
        @Assert(!archPayloadShapeCurrent(pl))
        @Assert(Json.has(Json.parse(readFileTextOr(jsonPath, "")).getOrThrow(), "probe"))   // 落盘的仍是合法 JSON，探针原样
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-shape-demo"]), rctx) == 0)
        // 自愈重建：载荷换回当前形状，版本 +1；产物里带上嵌入间距
        let pl2 = Json.parse(readFileTextOr(jsonPath, "")).getOrThrow()
        @Assert(archPayloadShapeCurrent(pl2))
        @Assert(Json.intAt(pl2, "updateCount", -1) == 1)
        @Assert(Json.numAt(Json.getOr(pl2, "geo"), "embSlotW", -1.0) == ARCH_EMB_SLOT_W)
        @Assert(Json.numAt(Json.getOr(pl2, "geo"), "embSpread", -1.0) == ARCH_EMB_SPREAD)
        let html = readFileTextOr(htmlPath, "")
        @Assert(html.contains("\"embSlotW\"") && html.contains("\"embSpread\""))
        // 形状已是当前：再渲染不再重建（版本不动）
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-shape-demo"]), rctx) == 0)
        @Assert(Json.intAt(Json.parse(readFileTextOr(jsonPath, "")).getOrThrow(), "updateCount", -1) == 1)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// arch gen / update / query / render 全链路：
/// gen 首版 = 0（meta 包装 + 布局坐标落盘）；update 新鲜跳过（逐字节未变）；
/// --force 重建 +1；render arch 首绘内嵌复用标记 → 改脏复用（不重写）→
/// 源变化重建 +1 后重绘；query 三视图（形状断言落在 core 构造器上）。
@Test
func testArchPipelineGenUpdateQueryRender(): Unit {
    let base = "/tmp/deepgit-arch-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = archCliFixtureProject(base, "arch-demo")
        let ctx = CliContext(ArrayList<String>(["arch"]))
        let rctx = CliContext(ArrayList<String>(["render"]))
        let store = deepgitPath(["store", p.id])
        let jsonPath = store + "/arch.json"
        let htmlPath = store + "/render/arch.html"

        // ── gen：首版（第 0 版）──
        @Assert(cmdArch(ArrayList<String>(["gen", "arch-demo"]), ctx) == 0)
        @Assert(fileExists(jsonPath))
        // 不变量 1：产物不进项目工作区
        @Assert(!fileExists(p.path + "/arch.json"))
        @Assert(!fileExists(p.path + "/render"))
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) =>
                // meta 包装（probe/updateCount/generatedAt/en 恒发）
                @Assert(Json.intAt(pl, "updateCount", -1) == 0)
                @Assert(!Json.strAt(pl, "generatedAt", "").isEmpty())
                @Assert(Json.has(pl, "probe"))
                @Assert(Json.has(pl, "en"))
                // archJson 全量：布局坐标在 modules x/y/w/h 与 lanes（绘图直接消费）
                @Assert(Json.has(pl, "lanes"))
                @Assert(Json.has(pl, "drilldown"))
                @Assert(Json.intAt(pl, "totalFiles", 0) == 2)
                let mods = Json.arrAt(pl, "modules")
                @Assert(Int64(mods.size) == 2)
                for (m in mods) {
                    @Assert(Json.has(m, "x") && Json.has(m, "y"))
                    @Assert(Json.has(m, "w") && Json.has(m, "h"))
                    // 治理四键恒发（0 也发）
                    @Assert(Json.has(m, "fanIn") && Json.has(m, "fanOut"))
                    @Assert(Json.has(m, "instability"))
                }
            case None => @Assert(false)
        }

        // ── update：新鲜 → 跳过（逐字节未动）──
        let jsonBefore = readFileTextOr(jsonPath, "")
        @Assert(cmdArch(ArrayList<String>(["update", "arch-demo"]), ctx) == 0)
        @Assert(readFileTextOr(jsonPath, "") == jsonBefore)

        // ── update --force：重建 +1 ──
        @Assert(cmdArch(ArrayList<String>(["update", "arch-demo", "--force"]), ctx) == 0)
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) => @Assert(Json.intAt(pl, "updateCount", -1) == 1)
            case None => @Assert(false)
        }

        // ── render arch：首绘，内嵌复用判定标记 ──
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-demo"]), rctx) == 0)
        @Assert(fileExists(htmlPath))
        let htmlV1 = readFileTextOr(htmlPath, "")
        @Assert(htmlV1.contains("updateCount=1"))
        @Assert(htmlV1.contains("window.__ARCH__"))

        // 复用态：产物改脏后再 render——复用意味着脏标记还在（没有重写）
        writeFileAtomic(htmlPath, htmlV1 + "<!-- DIRTY-MARKER -->")
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-demo"]), rctx) == 0)
        @Assert(readFileTextOr(htmlPath, "").contains("DIRTY-MARKER"))

        // 源变化 → arch update 重建 +1 → render 重绘（脏标记被覆盖）
        writeFileAtomic("${p.path}/src/cli/extra.cj", "package demo.cli\n\npublic func extra(): Int64 { return 2 }\n")
        @Assert(cmdArch(ArrayList<String>(["update", "arch-demo"]), ctx) == 0)
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) => @Assert(Json.intAt(pl, "updateCount", -1) == 2)
            case None => @Assert(false)
        }
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-demo"]), rctx) == 0)
        let htmlV2 = readFileTextOr(htmlPath, "")
        @Assert(!htmlV2.contains("DIRTY-MARKER"))
        @Assert(htmlV2.contains("updateCount=2"))

        // --out 导出副本
        let outCopy = base + "/copy-arch.html"
        @Assert(cmdRender(ArrayList<String>(["arch", "arch-demo", "--out", outCopy]), rctx) == 0)
        @Assert(readFileTextOr(outCopy, "").size > 0)

        // ── query 三视图（形状断言落在 core 构造器上——stdout 捕获不到）──
        let payload = Json.parse(readFileTextOr(jsonPath, "")).getOrThrow()
        let ov = archOverviewJson(p, payload, false)
        @Assert(Json.intAt(ov, "updateCount", -1) == 2)
        @Assert(Json.has(ov, "selfHealed"))          // 恒发（false 也发）
        @Assert(Json.arrAt(ov, "modules").size == 2)
        let viol = archViolationsJson(p, payload, false)
        @Assert(Json.intAt(viol, "violationCount", -1) >= 1)   // util → cli 违规
        @Assert(Json.strArrAt(viol, "cycleModules").size >= 2) // 双向引用成环
        let mod = archModuleJson(p, payload, "util", false)
        @Assert(mod.isSome())
        let mo = mod.getOrThrow()
        @Assert(Json.arrAt(mo, "dependsOn").size >= 1)
        @Assert(Json.arrAt(mo, "dependedBy").size >= 1)
        @Assert(archModuleJson(p, payload, "__no_such_module__", false).isNone())
        // 命令面 exit code：三视图 0；查不到的模块 1（不编结果）
        @Assert(cmdArch(ArrayList<String>(["query", "arch-demo"]), ctx) == 0)
        @Assert(cmdArch(ArrayList<String>(["query", "arch-demo", "--violations"]), ctx) == 0)
        @Assert(cmdArch(ArrayList<String>(["query", "arch-demo", "util"]), ctx) == 0)
        @Assert(cmdArch(ArrayList<String>(["query", "arch-demo", "__no_such_module__"]), ctx) == 1)

        // ── arch.json 被删 → query 自愈重建 ──
        // arch.json 是版本号的**唯一**记忆（index 还有 db 与 json 两处互备），
        // 删后从 0 起版——旧 render 的复用判定不受影响：generatedAt 参与比对，
        // 「旧版本 0」与「新版本 0」不会被误当同一份产物。
        removePathIfExists(jsonPath)
        @Assert(cmdArch(ArrayList<String>(["query", "arch-demo"]), ctx) == 0)
        match (Json.parse(readFileTextOr(jsonPath, ""))) {
            case Some(pl) => @Assert(Json.intAt(pl, "updateCount", -1) == 0)
            case None => @Assert(false)
        }
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// confidence gen / query 链路：
/// query 先行 → 快照缺席 exit 1（不自动触发 gen）；gen 首版带 index 前置自愈
///（confidence.json + index.json 同落，--db 缺省不写）；query 只读（内容与
/// store 文件集都不变）；过滤组合走 confidenceQueryJson 唯一构造；
/// render index --confidence 的消费衔接（overlay 被换上）。
@Test
func testConfidenceGenQueryLifecycle(): Unit {
    let base = "/tmp/deepgit-cf-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "cf-demo")
        let ctx = CliContext(ArrayList<String>(["confidence"]))
        let store = deepgitPath(["store", p.id])
        let jsonPath = store + "/confidence.json"
        let dbPath = store + "/confidence.db"
        let indexPath = store + "/index.json"

        // ── query 先行：快照缺席 → exit 1，且不产生任何文件（读不带写的副作用）──
        var threw = false
        var exitCode: Int64 = -1
        try {
            let _ = cmdConfidence(ArrayList<String>(["query", "cf-demo"]), ctx)
        } catch (e: DgError) {
            threw = true
            exitCode = e.exitCode
        }
        @Assert(threw)
        @Assert(exitCode == 1)
        @Assert(!fileExists(jsonPath))
        @Assert(!fileExists(indexPath))

        // ── gen：快照落盘 + index 前置自愈产物同在；--db 缺省不写 ──
        @Assert(cmdConfidence(ArrayList<String>(["gen", "cf-demo"]), ctx) == 0)
        @Assert(fileExists(jsonPath))
        @Assert(fileExists(indexPath))
        @Assert(!fileExists(dbPath))
        let before = readFileTextOr(jsonPath, "")
        match (Json.parse(before)) {
            case Some(snap) =>
                @Assert(Json.intAt(snap, "indexUpdateCount", -1) == 0)
                @Assert(!Json.strAt(snap, "generatedAt", "").isEmpty())
                @Assert(Json.has(snap, "score"))
                @Assert(Json.has(snap, "dimensions"))
                @Assert(Json.has(snap, "files"))
                @Assert(Json.has(snap, "cappedTotal") && Json.has(snap, "cappedKind"))
                @Assert(Json.has(snap, "astNote"))
                @Assert(Json.arrAt(snap, "findings").size >= 1)   // beta 是孤儿
            case None => @Assert(false)
        }

        // ── query 只读语义：多次查询后 confidence.json 逐字节不变 ──
        @Assert(cmdConfidence(ArrayList<String>(["query", "cf-demo"]), ctx) == 0)
        @Assert(cmdConfidence(ArrayList<String>(["query", "cf-demo", "--kind", "orphan"]), ctx) == 0)
        @Assert(cmdConfidence(ArrayList<String>(["query", "cf-demo", "--file", "src/a.cj", "--top", "1"]), ctx) == 0)
        @Assert(readFileTextOr(jsonPath, "") == before)

        // ── 过滤组合（唯一构造 confidenceQueryJson 的形状断言）──
        let snap = Json.parse(before).getOrThrow()
        let noFilter = confidenceQueryJson(snap, p, "", "", "", -1, -1)
        @Assert(Json.has(noFilter, "score"))
        @Assert(Json.has(noFilter, "dimensions"))
        @Assert(Json.has(noFilter, "penaltyByFile"))
        @Assert(Json.has(noFilter, "cappedTotal"))
        @Assert(Json.intAt(noFilter, "findingCount", -1) >= 1)
        @Assert(Json.has(noFilter, "indexUpdateCount"))
        let byKind = confidenceQueryJson(snap, p, "", "", "orphan", -1, -1)
        @Assert(Json.intAt(byKind, "matched", 0) >= 1)
        for (f in Json.arrAt(byKind, "findings")) {
            @Assert(Json.strAt(f, "kind", "") == "orphan")
        }
        @Assert(Json.intAt(confidenceQueryJson(snap, p, "", "", "", -1, 1), "shown", -1) == 1)
        // 查不到的过滤 = 明说 0 条，不是编结果
        let none = confidenceQueryJson(snap, p, "", "", "__no_such_kind__", -1, -1)
        @Assert(Json.intAt(none, "matched", -1) == 0)
        @Assert(Json.intAt(none, "shown", -1) == 0)

        // ── --db 显式写 confidence.db ──
        @Assert(cmdConfidence(ArrayList<String>(["gen", "cf-demo", "--db"]), ctx) == 0)
        @Assert(fileExists(dbPath))

        // ── render index --confidence 的消费衔接：confidence.json 被换上（overlay）──
        let rctx = CliContext(ArrayList<String>(["render"]))
        let core = renderIndexCore(p, true, true, "")
        @Assert(Json.strAt(core, "confidence", "") == "overlay")
        let htmlConf = readFileTextOr(Json.strAt(core, "path", ""), "")
        // confidence.json 的快照键进页面 = 叠层真的被消费（不是 payload 内嵌的旧摘要）
        @Assert(htmlConf.contains("indexUpdateCount"))

        // gen 之后再 query 仍只读（gen 写、query 读，双向不越界）
        let afterGen = readFileTextOr(jsonPath, "")
        @Assert(cmdConfidence(ArrayList<String>(["query", "cf-demo", "--weight", "5"]), ctx) == 0)
        @Assert(readFileTextOr(jsonPath, "") == afterGen)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// JSON 对象的键集比对（升序逐项；expected 为空格分隔的键名）。
func cliJsonKeysAre(o: JsonValue, expected: String): Bool {
    func sortKeys(keys: ArrayList<String>): Unit {
        var i: Int64 = 1
        while (i < Int64(keys.size)) {
            let v = keys[i]
            var j: Int64 = i - 1
            while (j >= 0 && keys[j] > v) {
                keys[j + 1] = keys[j]
                j -= 1
            }
            keys[j + 1] = v
            i += 1
        }
    }
    var got = ArrayList<String>()
    match (o) {
        case JObj(m) =>
            for ((k, _) in m) { got.add(k) }
        case _ => ()
    }
    let want = ArrayList<String>()
    for (k in expected.split(" ")) { want.add(k) }
    sortKeys(got)
    sortKeys(want)
    if (got.size != want.size) { return false }
    var i: Int64 = 0
    while (i < Int64(got.size)) {
        if (got[i] != want[i]) { return false }
        i += 1
    }
    return true
}

/// 阶段二 C：`render index --confidence` 的快照过期校验。
///
/// 快照依据的索引版本 != 当前索引版本 ⇒ **不叠加旧快照**（页面上找不到快照独有的键）、
/// 回执 confidence=stale / staleConfidence=true / confidenceIndexUpdateCount=快照依据的版本；
/// 同版 ⇒ overlay；不带 --confidence ⇒ embedded 且 staleConfidence=false（恒发）。
/// 三种状态下回执键集相同（键集不随数据状态漂）。
/// 复用判定含置信度状态指纹：同一索引版本下，快照由新变旧 / 重新生成 / 带不带
/// --confidence 都必须重绘——否则回执里的 confidence/staleConfidence 描述的是
/// **上一份请求**画出来的产物。
@Test
func testRenderIndexRejectsStaleConfidence(): Unit {
    let base = "/tmp/deepgit-cfstale-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    func withConf(): JsonValue {
        let a = Json.obj()
        Json.set(a, "name", Json.of("cf-stale"))
        Json.set(a, "confidence", Json.of(true))
        return a
    }
    try {
        let p = dbCliFixtureProject(base, "cf-stale")
        let store = deepgitPath(["store", p.id])
        let htmlPath = store + "/render/index.html"
        let ctx = CliContext(ArrayList<String>(["render"]))
        let receiptKeys = "confidence confidenceIndexUpdateCount generatedAt path project reused selfHealed staleConfidence updateCount"
        // 快照独有的键：payload 内嵌的 confidence 块没有它，页面里出现 = 快照被叠上去了
        let snapMark = "indexUpdateCount"

        // ── ① 不带 --confidence：embedded；staleConfidence 恒发 false ──
        let plain = renderIndexCore(p, false, false, "")
        @Assert(cliJsonKeysAre(plain, receiptKeys))
        @Assert(Json.strAt(plain, "confidence", "") == "embedded")
        @Assert(!Json.boolAt(plain, "staleConfidence", true))
        @Assert(Json.intAt(plain, "confidenceIndexUpdateCount", 0) == -1)
        @Assert(!readFileTextOr(htmlPath, "").contains(snapMark))

        // ── ② gen：快照与索引同版（都是首版）⇒ overlay ──
        @Assert(cmdConfidence(ArrayList<String>(["gen", "cf-stale"]), ctx) == 0)
        let fresh = renderIndexCore(p, true, false, "")
        @Assert(cliJsonKeysAre(fresh, receiptKeys))
        @Assert(Json.strAt(fresh, "confidence", "") == "overlay")
        @Assert(!Json.boolAt(fresh, "staleConfidence", true))
        @Assert(Json.intAt(fresh, "confidenceIndexUpdateCount", -1) == 0)
        @Assert(readFileTextOr(htmlPath, "").contains(snapMark))

        // ── ③ 源码变了：索引自愈成第 1 版，首版快照 ⇒ 过期，不叠加 ──
        writeFileAtomic(p.path + "/src/a.cj", """
package demo

public func alpha(s: String): String {
    return s
}

public func beta(): String {
    return alpha("x")
}

public func gamma(): String {
    return alpha("y")
}
""")
        let stale = renderIndexCore(p, true, false, "")
        @Assert(cliJsonKeysAre(stale, receiptKeys))
        @Assert(Json.boolAt(stale, "selfHealed", false))
        @Assert(Json.intAt(stale, "updateCount", -1) == 1)
        @Assert(Json.strAt(stale, "confidence", "") == "stale")
        @Assert(Json.boolAt(stale, "staleConfidence", false))
        @Assert(Json.intAt(stale, "confidenceIndexUpdateCount", -1) == 0)
        let staleHtml = readFileTextOr(htmlPath, "")
        // 旧快照一个字节都没叠上去；页面如实说过期（与回执同一句）
        @Assert(!staleHtml.contains(snapMark))
        @Assert(staleHtml.contains("confidence=stale:0"))
        @Assert(staleHtml.contains("confStaleNote"))
        @Assert(staleHtml.contains(indexVersionLabel(0)))
        @Assert(staleHtml.contains(indexVersionLabel(1)))

        // ── ④ 过期状态下重跑：指纹相同 ⇒ 复用（产物里带着过期说明，复用是如实的）──
        let staleAgain = renderIndexCore(p, true, false, "")
        @Assert(Json.boolAt(staleAgain, "reused", false))
        @Assert(Json.boolAt(staleAgain, "staleConfidence", false))

        // ── ⑤ 重新 gen（快照依据第 1 版）：指纹变了 ⇒ 重绘并叠加 ──
        @Assert(cmdConfidence(ArrayList<String>(["gen", "cf-stale"]), ctx) == 0)
        let fresh2 = renderIndexCore(p, true, false, "")
        @Assert(!Json.boolAt(fresh2, "reused", true))
        @Assert(Json.strAt(fresh2, "confidence", "") == "overlay")
        @Assert(Json.intAt(fresh2, "confidenceIndexUpdateCount", -1) == 1)
        @Assert(readFileTextOr(htmlPath, "").contains(snapMark))

        // ── ⑥ 同一索引、不带 --confidence：指纹不同 ⇒ 重绘（不复用叠了快照的那份）──
        let plain2 = renderIndexCore(p, false, false, "")
        @Assert(!Json.boolAt(plain2, "reused", true))
        @Assert(Json.strAt(plain2, "confidence", "") == "embedded")
        @Assert(!Json.boolAt(plain2, "staleConfidence", true))
        @Assert(!readFileTextOr(htmlPath, "").contains(snapMark))

        // ── ⑦ MCP render：同一份回执（staleConfidence / 快照依据的版本随 structured 文本带出）──
        writeFileAtomic(p.path + "/src/a.cj", readFileTextOr(p.path + "/src/a.cj", "") + "\n// changed\n")
        let mcpRes = mcpCallTool("render", withConf())
        @Assert(!mcpIsError(mcpRes))
        let mcpText = mcpTextOf(mcpRes)
        @Assert(mcpText.contains("\"staleConfidence\": true"))
        @Assert(mcpText.contains("\"confidence\": \"stale\""))
        @Assert(mcpText.contains("\"confidenceIndexUpdateCount\": 1"))
        @Assert(mcpText.contains("\"updateCount\": 2"))

        // ── ⑧ 文本回执走同一条判定（过期说明打印一次，不抛异常）──
        @Assert(cmdRender(ArrayList<String>(["index", "cf-stale", "--confidence"]), ctx) == 0)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 阶段二 A：confidence query 把符号键带出来，键集恒定。
/// confidence.json 的每条 finding 键集 = FINDING_JSON_KEYS（唯一构造点 findingJson）；
/// beta（孤儿）的 id 与 codegraph.db 的 nodes.sid 同一个键；confidence.db 的 findings 表
/// 同步带出；旧快照（加 id / qual 之前写的）经 query 出去键集不变（缺的键补空串）；
/// MCP dendro_query 的文本与 structuredContent 是同一份 JSON。
@Test
func testConfidenceQueryCarriesSymbolKeys(): Unit {
    let base = "/tmp/deepgit-cfkeys-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    func withKind(json: Bool): JsonValue {
        let a = Json.obj()
        Json.set(a, "name", Json.of("cf-keys"))
        Json.set(a, "kind", Json.of("orphan"))
        Json.set(a, "json", Json.of(json))
        return a
    }
    try {
        let p = dbCliFixtureProject(base, "cf-keys")
        let store = deepgitPath(["store", p.id])
        let ctx = CliContext(ArrayList<String>(["confidence"]))
        @Assert(cmdConfidence(ArrayList<String>(["gen", "cf-keys", "--db"]), ctx) == 0)
        let betaId = "f:src/a.cj:7:beta"
        let keyText = joinStrings(FINDING_JSON_KEYS, " ")

        // ① 持久化快照：键集恒定；beta 的符号键
        let snap = Json.parse(readFileTextOr(store + "/confidence.json", "")).getOrThrow()
        var sawBeta = false
        for (f in Json.arrAt(snap, "findings")) {
            @Assert(cliJsonKeysAre(f, keyText))
            if (Json.strAt(f, "symbol", "") == "beta") {
                sawBeta = true
                @Assert(Json.strAt(f, "id", "") == betaId)
                @Assert(Json.strAt(f, "qual", "") == "beta")
            }
        }
        @Assert(sawBeta)
        // ② 与索引同键：codegraph.db 里 beta 的 sid 就是它
        let ro = SqliteDb.openReadonly(store + "/codegraph.db").getOrThrow()
        @Assert(dbCountCli(ro, "SELECT COUNT(*) FROM nodes WHERE sid='" + betaId + "'") == 1)
        ro.close()
        // ③ confidence.db 同步带出
        let cdb = SqliteDb.openReadonly(store + "/confidence.db").getOrThrow()
        @Assert(cdb.prepare("SELECT sid FROM findings WHERE sid='" + betaId + "' AND qual='beta'").getOrThrow().stepHasRow())
        @Assert(dbCountCli(cdb, "SELECT COUNT(*) FROM findings WHERE sid IS NULL OR qual IS NULL") == 0)
        cdb.close()
        // ④ query --json：同一份键
        let q = confidenceQueryJson(snap, p, "", "", "orphan", -1, -1)
        @Assert(Int64(Json.arrAt(q, "findings").size) >= 1)
        for (f in Json.arrAt(q, "findings")) {
            @Assert(cliJsonKeysAre(f, keyText))
            @Assert(Json.strAt(f, "id", "") == betaId)
        }
        // ⑤ 旧快照（没有 id / qual）：出口键集不变——缺的键补空串，不缺键
        // 只取 orphan 一类：下面按 --kind orphan 查，条数才对得上（夹具里若还有别的类别，
        // 「全部条数」与「orphan 条数」本来就不该相等）
        let oldFs = ArrayList<JsonValue>()
        for (f in Json.arrAt(snap, "findings")) {
            if (Json.strAt(f, "kind", "") != "orphan") { continue }
            let o = Json.obj()
            for (k in ["file", "line", "kind", "weight", "dim", "label", "symbol", "evidence"]) {
                Json.set(o, k, Json.getOr(f, k))
            }
            oldFs.add(o)
        }
        let oldSnap = Json.obj()
        Json.set(oldSnap, "findings", JArr(oldFs))
        Json.set(oldSnap, "generatedAt", Json.getOr(snap, "generatedAt"))
        Json.set(oldSnap, "indexUpdateCount", Json.getOr(snap, "indexUpdateCount"))
        let qo = confidenceQueryJson(oldSnap, p, "", "", "orphan", -1, -1)
        @Assert(Int64(Json.arrAt(qo, "findings").size) == oldFs.size)
        for (f in Json.arrAt(qo, "findings")) {
            @Assert(cliJsonKeysAre(f, keyText))
            @Assert(Json.strAt(f, "id", "x") == "")
            @Assert(Json.strAt(f, "qual", "x") == "")
        }
        // ⑥ MCP：文本投影带符号 ID；structuredContent 与文本是同一份 JSON
        let t = mcpCallTool("dendro_query", withKind(false))
        @Assert(!mcpIsError(t))
        @Assert(mcpTextOf(t).contains("符号 ID：" + betaId))
        let sc = Json.getOr(t, "structuredContent")
        @Assert(Json.strAt(Json.arrAt(sc, "findings")[0], "id", "") == betaId)
        let j = mcpCallTool("dendro_query", withKind(true))
        @Assert(mcpTextOf(j).contains("\"id\": \"" + betaId + "\""))
        @Assert(Json.has(j, "structuredContent"))
        @Assert(Json.strAt(Json.arrAt(Json.getOr(j, "structuredContent"), "findings")[0], "id", "") == betaId)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 阶段二 D：两份渲染产物里不得出现本机绝对路径（进度库目录 / 沙箱 home / 项目目录都不内嵌）；
/// 回执里的 path 是给调用方的落盘位置，不在此列。
@Test
func testRenderProductsCarryNoMachinePaths(): Unit {
    let base = "/tmp/deepgit-nomachine-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "no-path")
        let ctx = CliContext(ArrayList<String>(["confidence"]))
        @Assert(cmdConfidence(ArrayList<String>(["gen", "no-path"]), ctx) == 0)
        let idx = renderIndexCore(p, true, false, "")
        @Assert(Json.strAt(idx, "confidence", "") == "overlay")
        let indexHtml = readFileTextOr(Json.strAt(idx, "path", ""), "")
        @Assert(indexHtml.contains("copySymbolId: \"复制符号 ID\""))
        @Assert(!indexHtml.contains(base))
        let arch = renderArchCore(p, false, "")
        let archHtml = readFileTextOr(Json.strAt(arch, "path", ""), "")
        @Assert(archHtml.contains("COPYMODW = \"复制模块路径\""))
        @Assert(!archHtml.contains(base))
        @Assert(!archHtml.contains(testHome))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// MCP 新工具面回执：arch_gen / arch_query / index_gen / index_query /
/// dendro_gen / dendro_query / render 走与 CLI 相同的内部函数，
/// 回执只带事实与路径（HTML 落盘，不内塞全文）；旧 codegraph_* 别名仍可用。
@Test
func testMcpGraphToolFaceReceipts(): Unit {
    let base = "/tmp/deepgit-mcpface-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    func withName(n: String): JsonValue {
        let a = Json.obj()
        Json.set(a, "name", Json.of(n))
        return a
    }
    try {
        let p = dbCliFixtureProject(base, "mcp-face")
        let store = deepgitPath(["store", p.id])

        // 工具清单：新工具面齐全；旧 codegraph_*（patch 除外）带「旧名别名」标注
        let tools = Json.arrAt(mcpToolList(), "tools")
        let names = HashSet<String>()
        for (t in tools) {
            names.add(Json.strAt(t, "name", ""))
        }
        for (n in ["arch_gen", "arch_update", "arch_query", "index_gen", "index_update",
                   "index_overview", "index_query", "dendro_gen", "dendro_query", "render"]) {
            @Assert(names.contains(n))
        }
        for (t in tools) {
            let n = Json.strAt(t, "name", "")
            if (n == "codegraph_overview" || n == "codegraph_tree" || n == "codegraph_symbol"
                || n == "codegraph_impact" || n == "codegraph_arch" || n == "codegraph_confidence") {
                @Assert(Json.strAt(t, "description", "").contains("旧名别名"))
            }
        }

        // arch_gen：摘要回执 + arch.json 落盘；format=json 出全量（含 lanes，不含 HTML）
        let genRes = mcpCallTool("arch_gen", withName("mcp-face"))
        @Assert(!mcpIsError(genRes))
        @Assert(mcpTextOf(genRes).contains("arch.json"))
        @Assert(fileExists(store + "/arch.json"))
        let genJsonArgs = withName("mcp-face")
        Json.set(genJsonArgs, "format", Json.of("json"))
        let genJsonRes = mcpCallTool("arch_gen", genJsonArgs)
        @Assert(mcpTextOf(genJsonRes).contains("\"lanes\""))
        @Assert(!mcpTextOf(genJsonRes).contains("<!DOCTYPE"))

        // arch_query：总览 JSON 回执
        let qRes = mcpCallTool("arch_query", withName("mcp-face"))
        @Assert(!mcpIsError(qRes))
        @Assert(mcpTextOf(qRes).contains("\"modules\""))
        // 查不到的模块 → isError（不编结果）
        let qMissArgs = withName("mcp-face")
        Json.set(qMissArgs, "module", Json.of("__no_such_module__"))
        @Assert(mcpIsError(mcpCallTool("arch_query", qMissArgs)))

        // index_gen：统计回执（updateCount/nodes）
        let igRes = mcpCallTool("index_gen", withName("mcp-face"))
        @Assert(!mcpIsError(igRes))
        @Assert(mcpTextOf(igRes).contains("\"updateCount\""))
        @Assert(mcpTextOf(igRes).contains("\"nodes\""))
        // index_query：符号查询（alpha 被 beta 调用）
        let iqArgs = withName("mcp-face")
        Json.set(iqArgs, "symbol", Json.of("alpha"))
        let iqRes = mcpCallTool("index_query", iqArgs)
        @Assert(!mcpIsError(iqRes))
        @Assert(mcpTextOf(iqRes).contains("\"callers\""))

        // dendro_gen：回执带快照路径与依据的索引版本
        let cgRes = mcpCallTool("dendro_gen", withName("mcp-face"))
        @Assert(!mcpIsError(cgRes))
        @Assert(mcpTextOf(cgRes).contains("\"indexUpdateCount\""))
        @Assert(fileExists(store + "/confidence.json"))
        // dendro_query：总览（findingCount）与过滤（kind）
        let cqRes = mcpCallTool("dendro_query", withName("mcp-face"))
        @Assert(!mcpIsError(cqRes))
        @Assert(mcpTextOf(cqRes).contains("\"findingCount\""))
        let cqKindArgs = withName("mcp-face")
        Json.set(cqKindArgs, "kind", Json.of("orphan"))
        let cqKindRes = mcpCallTool("dendro_query", cqKindArgs)
        @Assert(!mcpIsError(cqKindRes))
        @Assert(mcpTextOf(cqKindRes).contains("orphan"))
        // 快照缺席 → isError 且教回先 dendro_gen（不自动触发）
        removePathIfExists(store + "/confidence.json")
        let cqMissRes = mcpCallTool("dendro_query", withName("mcp-face"))
        @Assert(mcpIsError(cqMissRes))
        @Assert(mcpTextOf(cqMissRes).contains("dendro_gen"))

        // render：回执只带路径与复用判定，HTML 落盘
        let rArgs = withName("mcp-face")
        Json.set(rArgs, "target", Json.of("arch"))
        let rArchRes = mcpCallTool("render", rArgs)
        @Assert(!mcpIsError(rArchRes))
        @Assert(mcpTextOf(rArchRes).contains("\"reused\""))
        @Assert(mcpTextOf(rArchRes).contains("\"path\""))
        @Assert(fileExists(store + "/render/arch.html"))
        @Assert(mcpTextOf(rArchRes).size < 4000)   // 回执不内塞 HTML 全文
        let rIdxRes = mcpCallTool("render", withName("mcp-face"))
        @Assert(!mcpIsError(rIdxRes))
        @Assert(fileExists(store + "/render/index.html"))

        // 旧名别名仍可用（行为不变），patch 两工具不受影响
        @Assert(!mcpIsError(mcpCallTool("codegraph_overview", withName("mcp-face"))))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

// MARK: - 版本号单一真相源（引擎侧）

/// 版本串必须只有**一个**出处：`src/util/version.cj` 的常量。
///
/// ⚠️ 为什么：版本原来散在三处（cjpm.toml / CLI `version` 输出 / MCP server.version），
///   改一处忘一处 ⇒ 用户看到的版本与实际能力对不上。
/// ⚠️ cjpm.toml 那一处**没法**引用代码（Cangjie 无编译期常量注入），
///   所以「两处同值」由**本测试**钉死。
@Test
func testEngineVersionIsSingleSourced(): Unit {
    // —— cjpm.toml 的 version / cjc-version 必须与常量同值 ——
    let toml = readFileTextChecked("cjpm.toml").getOrThrow()
    var versionLine = ""
    var cjcLine = ""
    for (line in toml.split("\n")) {
        let t = line.trimAscii()
        if (t.startsWith("version = ")) {
            versionLine = t
        }
        if (t.startsWith("cjc-version = ")) {
            cjcLine = t
        }
    }
    @Assert(versionLine == "version = \"" + ENGINE_VERSION + "\"")
    @Assert(cjcLine == "cjc-version = \"" + CANGJIE_SDK_VERSION + "\"")

    // —— 源码里不许再有写死的版本字面量（改一处忘一处的复发点）——
    let cliSrc = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    @Assert(cliSrc.contains("ENGINE_VERSION"))
    @Assert(cliSrc.contains("CANGJIE_SDK_VERSION"))
    @Assert(!cliSrc.contains("\"" + ENGINE_VERSION + "\""))
    let mcpSrc = readFileTextChecked("src/cli/mcp.cj").getOrThrow()
    @Assert(mcpSrc.contains("ENGINE_VERSION"))
    @Assert(!mcpSrc.contains("\"" + ENGINE_VERSION + "\""))
}

/// MCP `initialize` 回包里的 server.version 必须等于**同一个**常量
/// （不是「某个看起来对的版本串」）。
@Test
func testMcpInitializeReportsEngineVersion(): Unit {
    let req = Json.obj()
    Json.set(req, "jsonrpc", Json.of("2.0"))
    Json.set(req, "id", Json.of(1))
    Json.set(req, "method", Json.of("initialize"))
    let r = mcpHandle(req).getOrThrow()
    let result = Json.getOr(r, "result")
    let server = Json.getOr(result, "serverInfo")
    @Assert(Json.strAt(server, "version", "") == ENGINE_VERSION)
}

// MARK: - 旧名别名的**机器可读**废弃标记

/// 品牌升级（置信度模块 → Dendro）：MCP 工具正名 dendro_*，旧名是别名——
/// 清单里新旧并存、schema 逐字节相同、旧名带 replacedBy；分发入口把旧名归一化到正名（行为不变）。
@Test
func testDendroToolRenamesKeepOldNamesAsAliases(): Unit {
    let pairs = [("confidence_gen", "dendro_gen"), ("confidence_query", "dendro_query"),
                 ("codegraph_patch_confidence", "dendro_patch_confidence"), ("codegraph_patch_merge", "dendro_patch_merge")]
    for (list in [mcpToolList(), agentToolsManifest()]) {
        let tools = Json.arrAt(list, "tools")
        for ((old, cur) in pairs) {
            @Assert(mcpCanonicalTool(old) == cur)
            @Assert(mcpCanonicalTool(cur) == cur)
            var oldTool = Option<JsonValue>.None
            var curTool = Option<JsonValue>.None
            for (t in tools) {
                let n = Json.strAt(t, "name", "")
                if (n == old) { oldTool = Some(t) }
                if (n == cur) { curTool = Some(t) }
            }
            @Assert(oldTool.isSome())
            @Assert(curTool.isSome())
            @Assert(Json.strAt(oldTool.getOrThrow(), "replacedBy", "") == cur)
            @Assert(Json.has(oldTool.getOrThrow(), "deprecated"))
            @Assert(!Json.has(curTool.getOrThrow(), "deprecated"))
            // 别名与正名的 schema 必须同一份
            @Assert(Json.pretty(Json.getOr(oldTool.getOrThrow(), "inputSchema")) ==
                Json.pretty(Json.getOr(curTool.getOrThrow(), "inputSchema")))
        }
    }
}

/// 旧名别名（`codegraph_*` 全部，加上品牌升级后置信度工具的旧名 `confidence_*` / `codegraph_patch_*`）
/// 必须带**机器可读**的废弃标记：
/// `deprecated: true` + `replacedBy: "<继任工具名>"`。
///
/// ⚠️ 为什么：描述里那句「（旧名别名，将移除）」只有**人**看得见；
///   客户端/宿主要「别再推荐这个工具」必须有机器可读字段。
/// ⚠️ 标记**不改变行为**：别名仍可用（既有测试钉住）。
/// ⚠️ `replacedBy` 指向的工具**必须真的在清单里**（拼错名字的标记等于没标记）。
@Test
func testAliasToolsCarryMachineReadableDeprecation(): Unit {
    let aliases = ["codegraph_overview", "codegraph_tree", "codegraph_symbol",
                   "codegraph_impact", "codegraph_arch", "codegraph_confidence",
                   "confidence_gen", "confidence_query", "codegraph_patch_confidence", "codegraph_patch_merge"]
    // 置信度工具的正名（Dendro）**不是**别名：不该被标废弃
    let notAliases = ["dendro_gen", "dendro_query", "dendro_patch_confidence", "dendro_patch_merge"]

    for (list in [mcpToolList(), agentToolsManifest()]) {
        let tools = Json.arrAt(list, "tools")
        let names = HashSet<String>()
        for (t in tools) {
            names.add(Json.strAt(t, "name", ""))
        }
        for (t in tools) {
            let n = Json.strAt(t, "name", "")
            if (aliases.contains(n)) {
                @Assert(Json.has(t, "deprecated"))
                match (Json.getOr(t, "deprecated")) {
                    case JBool(b) => @Assert(b)
                    case _ => @Assert(false)
                }
                let rep = Json.strAt(t, "replacedBy", "")
                @Assert(!rep.isEmpty())                 // 必须说出继任者
                @Assert(names.contains(rep))            // 继任者必须真的在清单里
                @Assert(!rep.startsWith("codegraph_"))  // 继任者不能是另一个别名
            } else {
                @Assert(!Json.has(t, "deprecated"))     // 非别名不许带标记
                @Assert(!Json.has(t, "replacedBy"))
            }
        }
        // patch 两工具仍在清单里（没被误标废弃）
        for (n in notAliases) {
            @Assert(names.contains(n))
        }
    }
}

// MARK: - 成员级索引：index 查询类命令（search / grep / refs / impact / file）

/// 成员级索引夹具：Kotlin（类 + 方法 + 顶层函数）、C++（原型 + 定义）、一行文本标记。
func idxMemberFixtureProject(base: String, name: String): ProjectEntry {
    let repo = base + "/repo"
    ensureDir("${repo}/k")
    writeFileAtomic("${repo}/k/app.kt", """
package k

// data class marker line

class App {
    fun run(): Int {
        return helper()
    }
}

fun helper(): Int {
    return 1
}
""")
    writeFileAtomic("${repo}/app.h", """
class App {
public:
    void start();
};
""")
    writeFileAtomic("${repo}/app.cpp", """
#include "app.h"

void App::start() {
    go();
}
""")
    let (p, ok) = addProject(repo, name, ArrayList<String>(), "")
    @Assert(ok)
    return p
}

/// 跑一条 index 命令并取退出码；不抛 = 它的返回值。
func idxExitOf(args: ArrayList<String>): Int64 {
    var code: Int64 = -1
    try {
        code = cmdIndex(args, CliContext(ArrayList<String>(["index"])))
    } catch (e: DgError) {
        code = e.exitCode
    }
    return code
}

/// 字符串升序（小表用插入排序：cli 包不引 std.sort，也不必为一处排序引包）。
func idxSortKeys(list: ArrayList<String>): Unit {
    let n = Int64(list.size)
    var i: Int64 = 1
    while (i < n) {
        var j = i
        while (j > 0 && list[j - 1] > list[j]) {
            let t = list[j - 1]
            list[j - 1] = list[j]
            list[j] = t
            j -= 1
        }
        i += 1
    }
}

func idxSortedKeys(o: JsonValue): ArrayList<String> {
    let out = ArrayList<String>()
    match (o) {
        case JObj(m) =>
            for ((k, _) in m) { out.add(k) }
        case _ => ()
    }
    idxSortKeys(out)
    return out
}

func idxKeysEqual(o: JsonValue, expected: Array<String>): Bool {
    let want = ArrayList<String>()
    for (k in expected) { want.add(k) }
    idxSortKeys(want)
    let got = idxSortedKeys(o)
    if (got.size != want.size) { return false }
    var i: Int64 = 0
    while (i < Int64(got.size)) {
        if (got[i] != want[i]) { return false }
        i += 1
    }
    return true
}

/// 六个 index 查询命令走真实 cmdIndex：参数错了报 usage（2），查不到报 1，
/// 查到报 0 —— 不吞参数、不编结果。
@Test
func testIndexQueryCommandsArityAndExitCodes(): Unit {
    let base = "/tmp/deepgit-idxq-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = idxMemberFixtureProject(base, "idx-q")
        @Assert(idxExitOf(ArrayList<String>(["gen", "idx-q"])) == 0)
        // query（既有命令，形态不变）
        @Assert(idxExitOf(ArrayList<String>(["query", "helper", "idx-q"])) == 0)
        // 限定名 = 类型名.方法名（包名不是 owner 的一部分）
        @Assert(idxExitOf(ArrayList<String>(["query", "App.run", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["query", "__nope__", "idx-q"])) == 1)
        @Assert(idxExitOf(ArrayList<String>(["query", "--file", "k/app.kt", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["query", "--file", "nope.kt", "idx-q"])) == 1)
        @Assert(idxExitOf(ArrayList<String>(["query", "helper", "idx-q", "extra"])) == 2)
        // search：带值 flag 全部生效；拼错的 kind / 非正 limit = usage
        @Assert(idxExitOf(ArrayList<String>(["search", "help", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["search", "help", "idx-q", "--kind", "func",
            "--lang", "kotlin", "--limit", "5", "--file", "k/app.kt"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["search", "zzz-no-match", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["search", "help", "idx-q", "--kind", "fn"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["search", "help", "idx-q", "--limit", "0"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["search", "help", "idx-q", "--limit", "abc"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["search"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["search", "a", "idx-q", "c"])) == 2)
        // grep：不依赖索引，-i / --context / --glob / --limit
        @Assert(idxExitOf(ArrayList<String>(["grep", "data class", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["grep", "DATA CLASS", "idx-q", "-i",
            "--context", "1", "--glob", "*.kt", "--limit", "1"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["grep", "x", "idx-q", "--ignore-case"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["grep", "x", "idx-q", "--context", "-1"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["grep"])) == 2)
        // refs / impact / file
        @Assert(idxExitOf(ArrayList<String>(["refs", "helper", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["refs", "__nope__", "idx-q"])) == 1)
        @Assert(idxExitOf(ArrayList<String>(["impact", "helper", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["impact", "helper", "idx-q", "--depth", "2"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["impact", "helper", "idx-q", "--depth", "0"])) == 2)
        @Assert(idxExitOf(ArrayList<String>(["impact", "__nope__", "idx-q"])) == 1)
        @Assert(idxExitOf(ArrayList<String>(["file", "k/app.kt", "idx-q"])) == 0)
        @Assert(idxExitOf(ArrayList<String>(["file", "nope.kt", "idx-q"])) == 1)
        @Assert(idxExitOf(ArrayList<String>(["file"])) == 2)
        // 未知子命令仍是 usage
        @Assert(idxExitOf(ArrayList<String>(["bogus"])) == 2)

        // ⚠️ 带值 flag 必须登记在 VALUE_FLAGS：否则它的值会被当成项目名
        //   （`--lang kotlin` ⇒ 去找叫 kotlin 的项目）。
        let refs = positionalsOnly(ArrayList<String>(["search", "help", "idx-q", "--kind", "func",
            "--lang", "kotlin", "--limit", "5", "--file", "k/app.kt", "--context", "2",
            "--glob", "*.kt", "--depth", "3"]), VALUE_FLAGS)
        @Assert(refs.size == 3)
        @Assert(refs[0] == "search")
        @Assert(refs[1] == "help")
        @Assert(refs[2] == "idx-q")
        // 新 flag 必须在白名单里（否则用户一用就报「未知 flag」）
        for (f in ["--lang", "--context", "--glob", "--ignore-case", "-i"]) {
            @Assert(KNOWN_FLAGS.contains(f))
        }
        // 项目工作区必须干净（不变量 1：产物不进项目工作区）
        @Assert(!fileExists(p.path + "/codegraph.db"))
        @Assert(!fileExists(p.path + "/index.json"))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 旧**数据形状**的索引即使源探针一致、库也是 v2，也算过期：更早的构建写下的索引，
/// index.json 里的函数节点没有成员级三键（qual / col / sig），画出的热力图没有定位列与签名。
/// 真机实拍抓到：探针一致 ≠ 数据形状一致。见证是 store_meta 的 payload_shape 行，不去读 payload。
@Test
func testIndexStalePayloadShapeIsRebuilt(): Unit {
    let base = "/tmp/deepgit-idxshape-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = idxMemberFixtureProject(base, "idx-shape")
        @Assert(idxExitOf(ArrayList<String>(["gen", "idx-shape"])) == 0)
        let dbPath = indexDbPathOf(p)
        @Assert(indexDbIsCurrent(dbPath))
        match (indexMetaRead(dbPath)) {
            case Some(m) =>
                @Assert(m.payloadShape == PAYLOAD_SHAPE)
                @Assert(m.payloadShape >= 1)
            case None => @Assert(false)
        }
        let (fresh0, _, _) = indexProbeFresh(p)
        @Assert(fresh0)
        // 抹掉 payload_shape 行 = 模拟更早的构建写的库：探针与源一致、schema 也是 v2
        let w = SqliteDb.open(dbPath).getOrThrow()
        @Assert(w.exec("DELETE FROM store_meta WHERE key = 'payload_shape'"))
        w.close()
        @Assert(indexDbIsCurrent(dbPath))            // 库本身仍是 v2
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.payloadShape == 0)   // 没有这一行 = 0
            case None => @Assert(false)
        }
        let (fresh, _, _) = indexProbeFresh(p)
        @Assert(!fresh)                              // 探针一致也不新鲜：形状是新鲜度的一部分
        let (count, healed) = indexEnsureFresh(p)
        @Assert(healed)
        @Assert(count == 1)                          // 版本号延续 +1
        match (indexMetaRead(dbPath)) {
            case Some(m) => @Assert(m.payloadShape == PAYLOAD_SHAPE)   // 重建后形状是新的
            case None => @Assert(false)
        }
        let (fresh2, _, _) = indexProbeFresh(p)
        @Assert(fresh2)                              // 再查不再重建
        let (_, healed2) = indexEnsureFresh(p)
        @Assert(!healed2)
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// 旧 schema（v1）的库即使源探针一致也算过期：overview / query 先重建再用；
/// overview 与 grep 两个出口的键集恒定。
@Test
func testIndexStaleSchemaIsRebuiltAndOutputKeySetsStable(): Unit {
    let base = "/tmp/deepgit-idxv1-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = idxMemberFixtureProject(base, "idx-v1")
        @Assert(idxExitOf(ArrayList<String>(["gen", "idx-v1"])) == 0)
        let dbPath = indexDbPathOf(p)
        @Assert(indexDbIsCurrent(dbPath))
        // 覆盖成 v1 库：generator 是旧版本，但 store_meta 里的源探针与当前源**一致**
        let probe = sourceProbeNow(p.path)
        removePathIfExists(dbPath)
        let w = SqliteDb.open(dbPath).getOrThrow()
        @Assert(w.exec("CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)"))
        @Assert(w.exec("CREATE TABLE store_meta(key TEXT PRIMARY KEY, value)"))
        @Assert(w.exec("INSERT INTO meta(key, value) VALUES('generator', 'moongit graph db v1')"))
        @Assert(w.exec("INSERT INTO store_meta(key, value) VALUES('source_probe', '"
            + Json.compact(probe.toJson()) + "')"))
        w.close()
        @Assert(!indexDbIsCurrent(dbPath))
        let (fresh, _, _) = indexProbeFresh(p)
        @Assert(!fresh)                       // 探针一致也不新鲜：schema 是新鲜度的一部分
        let (count, healed) = indexEnsureFresh(p)
        @Assert(healed)
        @Assert(count == 1)                   // 版本号延续 +1，不清零
        @Assert(indexDbIsCurrent(dbPath))
        // overview：两种状态（自愈过 / 没自愈过）键集相同
        match (indexOverviewRead(dbPath)) {
            case Some(ov) =>
                @Assert(ov.nodes >= 3)
                @Assert(ov.sites > 0)
                let overviewKeys: Array<String> = ["project", "updateCount", "generatedAt", "selfHealed",
                    "nodes", "edges", "files", "byKind", "sites", "unresolved", "tiers", "probe"]
                let a = indexOverviewJson(p, count, "T1", true, ov)
                let b = indexOverviewJson(p, 0, "T0", false, ov)
                @Assert(idxKeysEqual(a, overviewKeys))
                @Assert(idxKeysEqual(b, overviewKeys))
                let tierKeys: Array<String> = ["direct", "resolved", "guessed"]
                @Assert(idxKeysEqual(Json.getOr(a, "tiers"), tierKeys))
                @Assert(Json.intAt(Json.getOr(a, "tiers"), "guessed", -1) == ov.tierGuessed)
            case None => @Assert(false)
        }
        // grep：有命中 / 无命中 / 截断，三种数据状态键集相同
        let hitKeys: Array<String> = ["file", "line", "col", "text", "before", "after"]
        let grepKeys: Array<String> = ["query", "ignoreCase", "matches", "truncated", "filesScanned", "hits"]
        let hit = indexGrepJson(grepSources(p.path, "data class", false, 200, 1, ""), "data class", false)
        let miss = indexGrepJson(grepSources(p.path, "zzz", false, 200, 0, ""), "zzz", false)
        let cut = indexGrepJson(grepSources(p.path, "class", false, 1, 0, ""), "class", false)
        @Assert(idxKeysEqual(hit, grepKeys))
        @Assert(idxKeysEqual(miss, grepKeys))
        @Assert(idxKeysEqual(cut, grepKeys))
        @Assert(Json.intAt(hit, "matches", 0) == 1)
        @Assert(Json.intAt(miss, "matches", 0) == 0)
        @Assert(!Json.boolAt(miss, "truncated", true))
        @Assert(Json.boolAt(cut, "truncated", false))
        @Assert(Json.intAt(cut, "matches", 0) == 1)
        @Assert(Int64(Json.arrAt(miss, "hits").size) == 0)
        for (h in Json.arrAt(hit, "hits")) { @Assert(idxKeysEqual(h, hitKeys)) }
        @Assert(Int64(Json.arrAt(Json.arrAt(hit, "hits")[0], "before").size) == 1)
        // 两个出口的同一件事必须说一致：CLI 文本与 MCP 文本共用一个构造点
        @Assert(indexGrepText(hit).contains("data class"))
        @Assert(indexSearchText(indexSearch(dbPath, "help", "", "", "", 30), false).contains("helper"))
        @Assert(indexRefsText(indexRefs(dbPath, "helper").getOrThrow(), false).contains("k/app.kt"))
        @Assert(indexImpactText(indexImpact(dbPath, "helper", 4).getOrThrow(), false).contains("helper"))
        @Assert(indexFileQueryText(indexQueryFile(dbPath, "k/app.kt").getOrThrow(), false).contains("App.run"))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

/// MCP 的 index 查询工具面：五个新工具 + index_query 扩展；只读注解；结构化结果；
/// 数值参数严格；与 `cambium tools --json` 同步；旧别名原样。
@Test
func testMcpIndexToolsAreStructuredAndSyncedWithManifest(): Unit {
    let base = "/tmp/deepgit-idxmcp-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    func withName(n: String): JsonValue {
        let a = Json.obj()
        Json.set(a, "name", Json.of(n))
        return a
    }
    let added: Array<String> = ["index_search", "index_grep", "index_refs", "index_impact", "index_outline"]
    try {
        let p = idxMemberFixtureProject(base, "idx-mcp")
        let probe = sourceProbeNow(p.path)
        // ── 工具清单 ──
        let tools = Json.arrAt(mcpToolList(), "tools")
        @Assert(Int64(tools.size) == 43)     // 38 + 4（置信度工具正名 dendro_* 后，旧名四个保留为别名）+ get_velocity
        let names = HashSet<String>()
        var deprecated: Int64 = 0
        var readonly: Int64 = 0
        for (t in tools) {
            let n = Json.strAt(t, "name", "")
            names.add(n)
            if (Json.has(t, "deprecated")) { deprecated += 1 }
            if (Json.has(t, "annotations")) {
                // 只有只读工具带注解，且注解只说 readOnlyHint = true
                @Assert(MCP_READONLY_TOOLS.contains(n))
                @Assert(Json.boolAt(Json.getOr(t, "annotations"), "readOnlyHint", false))
                readonly += 1
            }
        }
        @Assert(deprecated == 10)            // 六个 codegraph_* 别名 + 置信度工具的四个旧名（confidence_* / codegraph_patch_*）
        @Assert(readonly == 7)               // index_query + 五个新工具 + get_velocity
        for (n in added) { @Assert(names.contains(n)) }
        // ── `cambium tools --json` 同步 ──
        let manifest = Json.arrAt(agentToolsManifest(), "tools")
        @Assert(Int64(manifest.size) == Int64(tools.size) + 4)  // MCP 全集 + 4 个历史 CLI 兼容名
        let mNames = HashSet<String>()
        var iqParams = ""
        for (t in manifest) {
            let n = Json.strAt(t, "name", "")
            mNames.add(n)
            if (n == "index_query") { iqParams = Json.strAt(t, "params", "") }
        }
        for (n in added) { @Assert(mNames.contains(n)) }
        @Assert(iqParams.contains("symbol"))
        @Assert(iqParams.contains("file"))
        // ── 结构化结果：文本摘要 + structuredContent（同一个对象），索引缺席时自愈 ──
        let a = withName("idx-mcp")
        Json.set(a, "pattern", Json.of("help"))
        let r = mcpCallTool("index_search", a)
        @Assert(!mcpIsError(r))
        @Assert(Json.has(r, "structuredContent"))
        let sc = Json.getOr(r, "structuredContent")
        @Assert(idxKeysEqual(sc, ["query", "mode", "total", "truncated", "results"]))
        @Assert(Json.intAt(sc, "total", 0) >= 1)
        @Assert(mcpTextOf(r).contains("helper"))
        // index_query：文本保持 JSON 全文（既有契约），结构化内容是同一个对象
        let qa = withName("idx-mcp")
        Json.set(qa, "symbol", Json.of("helper"))
        let qr = mcpCallTool("index_query", qa)
        @Assert(!mcpIsError(qr))
        @Assert(mcpTextOf(qr).contains("\"callers\""))
        match (Json.parse(mcpTextOf(qr))) {
            case Some(parsed) => @Assert(Json.compact(parsed) == Json.compact(Json.getOr(qr, "structuredContent")))
            case None => @Assert(false)
        }
        @Assert(idxKeysEqual(Json.getOr(qr, "structuredContent"),
            ["symbol", "ambiguous", "defs", "callers", "callees", "perDef"]))
        // refs / impact / outline / grep
        let ra = withName("idx-mcp")
        Json.set(ra, "symbol", Json.of("helper"))
        let rr = mcpCallTool("index_refs", ra)
        @Assert(!mcpIsError(rr))
        @Assert(Int64(Json.arrAt(Json.getOr(rr, "structuredContent"), "sites").size) >= 1)
        let ia = withName("idx-mcp")
        Json.set(ia, "symbol", Json.of("helper"))
        Json.set(ia, "depth", Json.of(2))
        let ir = mcpCallTool("index_impact", ia)
        @Assert(!mcpIsError(ir))
        @Assert(Int64(Json.arrAt(Json.getOr(ir, "structuredContent"), "impacted").size) >= 1)
        let oa = withName("idx-mcp")
        Json.set(oa, "file", Json.of("k/app.kt"))
        let or = mcpCallTool("index_outline", oa)
        @Assert(!mcpIsError(or))
        @Assert(idxKeysEqual(Json.getOr(or, "structuredContent"), ["file", "lang", "lines", "symbols", "calledBy", "calls"]))
        let ga = withName("idx-mcp")
        Json.set(ga, "pattern", Json.of("data class"))
        let gr = mcpCallTool("index_grep", ga)
        @Assert(!mcpIsError(gr))
        @Assert(Json.intAt(Json.getOr(gr, "structuredContent"), "matches", 0) == 1)
        // index_gen / index_update 也同时给文本与结构化内容（全部 index_* 工具一致）
        let gen = mcpCallTool("index_gen", withName("idx-mcp"))
        @Assert(!mcpIsError(gen))
        @Assert(idxKeysEqual(Json.getOr(gen, "structuredContent"),
            ["project", "rebuild", "updateCount", "generatedAt", "probe", "nodes", "edges", "files", "indexJson"]))
        let up = mcpCallTool("index_update", withName("idx-mcp"))
        @Assert(!mcpIsError(up))
        @Assert(idxKeysEqual(Json.getOr(up, "structuredContent"), ["project", "fresh", "updateCount", "probe"]))
        @Assert(Json.boolAt(Json.getOr(up, "structuredContent"), "fresh", false))
        let upJson = indexUpdateJson(p, false, 7, Some(probe))
        @Assert(idxKeysEqual(upJson, ["project", "fresh", "rebuilt", "updateCount", "generatedAt", "probe", "indexJson"]))
        // overview：与 CLI 同一个构造点（含 probe / sites / tiers）
        let ov = mcpCallTool("index_overview", withName("idx-mcp"))
        @Assert(!mcpIsError(ov))
        match (Json.parse(mcpTextOf(ov))) {
            case Some(o) =>
                @Assert(idxKeysEqual(o, ["project", "updateCount", "generatedAt", "selfHealed", "nodes",
                    "edges", "files", "byKind", "sites", "unresolved", "tiers", "probe"]))
            case None => @Assert(false)
        }
        // ── 严格契约：非整数 / 缺必填 / 查不到 ⇒ isError，不悄悄改参数 ──
        let bad1 = withName("idx-mcp")
        Json.set(bad1, "pattern", Json.of("help"))
        Json.set(bad1, "limit", Json.of(1.5))
        @Assert(mcpIsError(mcpCallTool("index_search", bad1)))
        let bad2 = withName("idx-mcp")
        Json.set(bad2, "pattern", Json.of("x"))
        Json.set(bad2, "context", Json.of(-1))
        @Assert(mcpIsError(mcpCallTool("index_grep", bad2)))
        let bad3 = withName("idx-mcp")
        Json.set(bad3, "symbol", Json.of("helper"))
        Json.set(bad3, "depth", Json.of("abc"))
        @Assert(mcpIsError(mcpCallTool("index_impact", bad3)))
        @Assert(mcpIsError(mcpCallTool("index_refs", withName("idx-mcp"))))       // 缺 symbol
        @Assert(mcpIsError(mcpCallTool("index_outline", withName("idx-mcp"))))    // 缺 file
        @Assert(mcpIsError(mcpCallTool("index_search", withName("idx-mcp"))))     // 缺 pattern
        let miss = withName("idx-mcp")
        Json.set(miss, "symbol", Json.of("__nope__"))
        @Assert(mcpIsError(mcpCallTool("index_refs", miss)))
        @Assert(mcpIsError(mcpCallTool("index_refs", withName("__no_such_project__"))))
    } finally {
        exitTestHome()
        removePathIfExists(base + "/repo")
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}


/// skill 教学包要自报版本：frontmatter 的 version 行 == ENGINE_VERSION（单一真相源，不手抄）。
@Test
func testSkillFrontmatterCarriesEngineVersion(): Unit {
    let md = skillMarkdown()
    @Assert(md.startsWith("---\nname: cambium\n"))
    let want = "\nversion: " + ENGINE_VERSION + "\n---\n"
    @Assert(md.contains(want))
}

/// 配方行（「- **…**：」开头）不得再教旧名别名：codegraph_* 里只有补丁三层的两个不是别名。
/// 清单里保留别名是为了与工具表对账，但「教 agent 怎么做」的地方必须是新工具面。
@Test
func testSkillRecipesDoNotTeachDeprecatedAliases(): Unit {
    let md = skillMarkdown()
    var recipeLines = 0
    for (line in md.split("\n")) {
        if (!line.startsWith("- **")) { continue }
        recipeLines += 1
        for (alias in ["codegraph_overview", "codegraph_tree", "codegraph_symbol",
                       "codegraph_impact", "codegraph_arch", "codegraph_confidence"]) {
            @Assert(!line.contains(alias))
        }
    }
    // 前提：真有配方行，否则上面整段空转成绿
    @Assert(recipeLines >= 8)
}

/// 代码定位配方把六个查询命令与置信度、渲染都点到了名——这是本轮给 agent 的主路径。
@Test
func testSkillRecipesCoverCodeLocationPath(): Unit {
    let md = skillMarkdown()
    for (needle in ["index_search", "index_outline", "index_query", "index_grep",
                    "index_refs", "index_impact", "dendro_gen", "dendro_query",
                    "render index", "ambiguous: true", "guessed", "f:<相对路径>:<行>:<名字>",
                    "原型的 id 回的也是定义", "声明处列在 decls",
                    "框架回调", "再说「编造了 API」"]) {
        @Assert(md.contains(needle))
    }
}

/// 品牌升级后的 `cambium dendro …` 命令组：与旧写法是同一套实现（别名转发），stdout 契约不变；
/// 缺参、未知子命令如实报用法错误，不静默成功。
/// check（现算、不落盘）与 query（只读快照）是两件事——上一版把它们并成一个名字是错的，
/// `query --llm` 并不存在；这条测试钉住三个出口都通。
@Test
func testDendroCommandGroupForwardsToLegacyHandlers(): Unit {
    let base = "/tmp/deepgit-dendro-cmd-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        let p = dbCliFixtureProject(base, "dendro-cmd")
        let store = deepgitPath(["store", p.id])
        let ctx = CliContext(ArrayList<String>(["dendro"]))
        // gen：现算并落盘快照（= confidence gen）
        @Assert(cmdDendro(ArrayList<String>(["gen", "dendro-cmd"]), ctx) == 0)
        @Assert(fileExists(store + "/confidence.json"))
        // query：只读快照（= confidence query）——新旧两个入口都通
        @Assert(cmdDendro(ArrayList<String>(["query", "dendro-cmd"]), ctx) == 0)
        @Assert(cmdConfidence(ArrayList<String>(["query", "dendro-cmd"]), ctx) == 0)
        // check：现算报告、不落盘（= graph confidence）
        @Assert(cmdDendro(ArrayList<String>(["check", "dendro-cmd", "--no-ast"]), ctx) == 0)
        // 缺参 / 未知子命令 → 用法错误
        let bad = [ArrayList<String>([]), ArrayList<String>(["nope"]), ArrayList<String>(["patch"]),
                   ArrayList<String>(["check"]), ArrayList<String>(["merge", "only-one.json"])]
        for (args in bad) {
            var threw = false
            try {
                cmdDendro(args, ctx)
            } catch (e: DgError) {
                threw = true
            }
            @Assert(threw)
        }
    } finally {
        removePathIfExists(base)
        exitTestHome()
        removePathIfExists(testHome)
    }
}

/// 两份能力清单（`tools --json` = agentToolsManifest ⇄ MCP `tools/list` =
/// mcpToolList）在**同名工具的参数集**上必须对账。#43 已钉住工具集基线与
/// 改名对，但参数级没有对账 —— render 就漂过一次：MCP schema 与处理器
/// 早已支持 target=check + artifact=arch|index，playbook 也教了
/// render(target=check, artifact=…)，而 manifest 没声明 artifact。
/// 客户端按 manifest 的 params 给模型建工具定义（不变量 21/49），
/// 模型在客户端环境永远拿不到 artifact 参数 —— playbook 教的调用
/// 注定缺参失败，而且没有任何一条既有检查会红。
///
/// 规则（两份清单服务于不同运行时，工具集本就可以不同；参数差异必须有意识）：
///   · manifest 声明的每个参数，MCP schema 必须也有（否则 MCP 环境调不到）；
///   · MCP schema 多出来的参数必须落在 mcpOnly 基线里（MCP 侧默认回 JSON /
///     默认写库等运行时形态参数，显式声明才许存在 —— 断言基线而不是
///     「应该相同」，否则会逼着人造假等价，同 #43 的口径）；
///   · 基线每条必须真实出现在 MCP schema 里（空转的基线等于没钉，不变量 22）。
@Test
func testToolManifestAndMcpSchemaParamsAgreeOnSharedTools(): Unit {
    func paramSetFromManifest(params: String): HashSet<String> {
        let s = HashSet<String>()
        if (params.isEmpty()) { return s }
        for (p in params.split(",")) {
            let n = p.trimAscii()
            if (!n.isEmpty()) { s.add(n) }
        }
        return s
    }
    func paramSetFromMcp(t: JsonValue): HashSet<String> {
        let s = HashSet<String>()
        // schema 由 mcpSchemaObject 构造、properties 恒在；
        // 缺席 = 结构坏了，落到这个分支就必须红
        match (Json.asObj(Json.getOr(Json.getOr(t, "inputSchema"), "properties"))) {
            case Some(props) =>
                for (pair in props) { s.add(pair[0]) }
            case None => @Assert(false)
        }
        return s
    }

    let mcpNames = HashSet<String>()
    let mcpSets = HashMap<String, HashSet<String>>()
    for (t in Json.arrAt(mcpToolList(), "tools")) {
        let n = Json.strAt(t, "name", "")
        mcpNames.add(n)
        mcpSets[n] = paramSetFromMcp(t)
    }
    // 前提守卫：MCP 清单抓到 0 个 = 下面对账全空转（不变量 22）
    @Assert(mcpNames.size >= 20)

    // MCP-only 参数基线：同名工具上 MCP schema 比 manifest 多出的参数。
    // 每条都是**有意识**的运行时形态差异（MCP 默认回 JSON / 默认写库）；
    // 新增差异必须在这里声明，而不是让清单静默漂。
    let mcpOnly: Array<(String, String)> = [
        ("run_deep_update", "scope"),
        ("arch_query", "json"),
        ("dendro_query", "json"),
        // 旧名别名在 agent 清单里也有一份（带废弃标记），schema 与正名同一份 ⇒ 同样多出 json
        ("confidence_query", "json"),
        ("index_gen", "db"),
    ]

    var shared = 0
    for (t in Json.arrAt(agentToolsManifest(), "tools")) {
        let n = Json.strAt(t, "name", "")
        if (!mcpNames.contains(n)) { continue }
        shared += 1
        let cliSet = paramSetFromManifest(Json.strAt(t, "params", ""))
        match (mcpSets.get(n)) {
            case Some(mcpSet) =>
                // 规则①：manifest 承诺的参数，MCP schema 必须也有
                for (p in cliSet) {
                    @Assert(mcpSet.contains(p))
                }
                // 规则②：MCP 多出的参数必须有意识（render 漂移就是这个方向的红）
                for (p in mcpSet) {
                    if (cliSet.contains(p)) { continue }
                    var allowed = false
                    for (bp in mcpOnly) {
                        if (bp[0] == n && bp[1] == p) { allowed = true }
                    }
                    @Assert(allowed)
                }
            case None => @Assert(false)
        }
    }
    // 前提守卫：交集太小 = 工具集大改（改名/增删），本测试覆盖面变了，
    // 必须显式面对而不是静默缩水
    @Assert(shared >= 20)

    // 基线不许空转：每条基线必须真实出现在 MCP schema 里
    for (bp in mcpOnly) {
        match (mcpSets.get(bp[0])) {
            case Some(mcpSet) => @Assert(mcpSet.contains(bp[1]))
            case None => @Assert(false)
        }
    }

    // render 点名（本次漂移的直接钉子）：render 没有 MCP-only 形态参数，
    // 两份清单的参数集必须**完全相等**（含 artifact）。
    var sawCliRender = false
    var sawMcpRender = false
    var cliRender = HashSet<String>()
    var mcpRender = HashSet<String>()
    for (t in Json.arrAt(agentToolsManifest(), "tools")) {
        if (Json.strAt(t, "name", "") == "render") {
            cliRender = paramSetFromManifest(Json.strAt(t, "params", ""))
            sawCliRender = true
        }
    }
    for (t in Json.arrAt(mcpToolList(), "tools")) {
        if (Json.strAt(t, "name", "") == "render") {
            mcpRender = paramSetFromMcp(t)
            sawMcpRender = true
        }
    }
    @Assert(sawCliRender)
    @Assert(sawMcpRender)
    @Assert(cliRender.contains("artifact"))
    @Assert(mcpRender.contains("artifact"))
    @Assert(cliRender.size == mcpRender.size)
    for (p in cliRender) { @Assert(mcpRender.contains(p)) }
    for (p in mcpRender) { @Assert(cliRender.contains(p)) }
}

/// #196 口径在 `render check` 上的回归：元数固定（check + kind + 项目 = 3），
/// 多出来的位置参数报 usage（exit 2），绝不静默吞。
/// 原实现直接按下标读 rest —— `render check arch proj EXTRA --json` 在
/// 真实二进制上 rc=0、EXTRA 无声蒸发（实测复现）；同族 graph/tools/add
/// 都有 rejectExtraPositionals，唯独这里漏了。
///
/// 拒收发生在 requireProject 之前，所以「多参数」这条不需要注册项目、
/// 也不需要 store 隔离；合法元数这条走完整路径（注册项目、断言 rc=0）。
@Test
func testRenderCheckRejectsExtraPositionals(): Unit {
    // 多出的位置参数 → usage（exit 2）
    var threw = false
    var code: Int64 = -1
    try {
        let _ = cmdRender(ArrayList<String>(["check", "arch", "someproj", "EXTRA"]),
                          CliContext(ArrayList<String>([])))
    } catch (e: DgError) {
        threw = true
        code = e.exitCode
    }
    @Assert(threw)
    @Assert(code == 2)

    // 缺元数（只有 check + kind）→ 同样 usage
    var threwShort = false
    try {
        let _ = cmdRender(ArrayList<String>(["check", "arch"]),
                          CliContext(ArrayList<String>([])))
    } catch (e: DgError) {
        threwShort = true
        @Assert(e.exitCode == 2)
    }
    @Assert(threwShort)

    // 合法元数（3 个位置参数）→ 走完探测路径，rc=0
    let base = "/tmp/deepgit-rendercheck-${nowMillis()}"
    let repo = base + "/repo"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        ensureDir(repo)
        gitRun(repo, ["init", "-b", "main"], false)
        writeFileAtomic(repo + "/a.txt", "1")
        gitRun(repo, ["add", "."], false)
        gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"], false)
        let (_, okProj) = addProject(repo, "render-check-demo", ArrayList<String>(), "")
        @Assert(okProj)
        let ctx = CliContext(ArrayList<String>([]))
        let rc = cmdRender(ArrayList<String>(["check", "arch", "render-check-demo"]), ctx)
        @Assert(rc == 0)
    } finally {
        exitTestHome()
        removePathIfExists(repo)
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

// ------------------------------ dendro delegate（捆绑 OCR 委托模式） ------------------------------

/// 写一个可执行的 shell sidecar（测试夹具）。仓颉 std 没有设置权限的 API，
/// 借 /bin/chmod（同本文件既有的 chmod 000 先例）。返回可执行文件的绝对路径。
func ocrTestSidecar(dir: String, name: String, script: String): String {
    ensureDir(dir)
    let p = dir + "/" + name
    writeFileAtomic(p, script)
    let r = execCapture("/bin/chmod", ["755", p], None, 5000)
    @Assert(r.exitCode == 0)
    return p
}

/// 剥掉注释后的 cli.cj 源码。源码 lint 必须先剥注释：解释缺陷的注释里
/// 必然引用被禁掉的写法，不剥就会假红。
func dendroDelegateStrippedSource(): String {
    let raw = readFileTextChecked("src/cli/cli.cj").getOrThrow()
    let sb = StringBuilder()
    var blk = CjStripState.Normal
    for (r in raw.split("\n")) {
        let (l, nb) = stripCjCommentEx(r, blk)
        blk = nb
        sb.append(l)
        sb.append("\n")
    }
    return sb.toString()
}

/// 取某个函数声明到下一个顶层函数之间的代码（不含注释）。找不到就断言失败，
/// 绝不返回空串——空串会让调用方的 lint 变成永绿的安全带。
func dendroDelegateFunctionBody(code: String, decl: String): String {
    let a = code.indexOf(decl)
    @Assert(a.isSome())
    let rest = code[a.getOrThrow()..]
    let b = rest.indexOf("\nfunc ")
    @Assert(b.isSome())
    return rest[0..b.getOrThrow()]
}

@Test
func testDendroDelegateArgsOnlyAllowPreviewAndRule(): Unit {
    // 委托模式只放行 OCR 的 preview / rule：review / scan 会在 OCR 进程里
    // 起 LLM、读 provider 密钥——引擎明确不提供这条通道，放行就等于把
    // 一条隐藏的 LLM 通道塞回引擎。拒绝必须是 usage（exit 2），不是静默转发。
    let ok = ocrDelegateArgs(ArrayList<String>(["delegate", "preview", "--json"]), true)
    @Assert(ok.size == 5)
    @Assert(ok[0] == "delegate")
    @Assert(ok[1] == "preview")
    @Assert(ok[2] == "--json")
    @Assert(ok[3] == "--format")
    @Assert(ok[4] == "json")

    let rule = ocrDelegateArgs(ArrayList<String>(["delegate", "rule", "src/a.py", "src/b.py"]), false)
    @Assert(rule.size == 4)
    @Assert(rule[0] == "delegate")
    @Assert(rule[1] == "rule")
    @Assert(rule[2] == "src/a.py")
    @Assert(rule[3] == "src/b.py")

    for (bad in ["review", "scan", "bogus"]) {
        var threw = false
        try {
            let _ = ocrDelegateArgs(ArrayList<String>(["delegate", bad]), false)
        } catch (e: DgError) {
            threw = true
            @Assert(e.exitCode == 2)
            // 错误信息必须告诉调用方「只支持 preview|rule」，不是含糊的「未知参数」
            @Assert(e.message.contains("preview|rule"))
        }
        @Assert(threw)
    }

    // 连模式都没给 → usage，不得当成 `delegate` 的默认模式跑起来
    var threwEmpty = false
    try {
        let _ = ocrDelegateArgs(ArrayList<String>(["delegate"]), false)
    } catch (e: DgError) {
        threwEmpty = e.exitCode == 2
    }
    @Assert(threwEmpty)

    // 命令分发真的接到了委托适配：cmdDendro 也必须拒绝 review（不是只有纯函数拒绝）
    var threwDispatch = false
    try {
        let _ = cmdDendro(ArrayList<String>(["delegate", "review"]), CliContext(ArrayList<String>([])))
    } catch (e: DgError) {
        threwDispatch = e.exitCode == 2
    }
    @Assert(threwDispatch)
}

@Test
func testDendroDelegateArgsForwardVerbatimAndMapJson(): Unit {
    // 委托契约归 OCR：除 `--json` → `--format json` 这一处映射外，
    // 参数必须逐字、逐序转发。顺序变了，`--` 前最后一个 flag 的语义就可能变。
    let all = ocrDelegateArgs(ArrayList<String>(["delegate", "preview", "--repo", "/r", "--from", "main",
        "--to", "HEAD", "--exclude", "a,b", "--rule", "/r.json", "--background", "bg",
        "--background-file", "ctx.md", "--max-git-procs", "4", "-f", "text"]), true)
    let expected = ["delegate", "preview", "--repo", "/r", "--from", "main", "--to", "HEAD",
        "--exclude", "a,b", "--rule", "/r.json", "--background", "bg",
        "--background-file", "ctx.md", "--max-git-procs", "4", "-f", "text"]
    @Assert(all.size == expected.size)
    for (i in 0..expected.size) {
        @Assert(all[i] == expected[i])
    }

    // 显式格式优先：用户给了 --format / -f / --format=… 时绝不再追加
    for (explicit in [ArrayList<String>(["delegate", "preview", "--format", "text"]),
                      ArrayList<String>(["delegate", "preview", "-f", "text"]),
                      ArrayList<String>(["delegate", "preview", "--format=json"]),
                      ArrayList<String>(["delegate", "preview", "-f=json"])]) {
        let out = ocrDelegateArgs(explicit, true)
        var formats = 0
        for (a in out) {
            if (a == "--format" || a == "-f" || a.startsWith("--format=") || a.startsWith("-f=")) {
                formats += 1
            }
        }
        @Assert(formats == 1)
        @Assert(out.size == explicit.size)   // 一个 token 都没多
    }

    // `--` 之后是字面量：路径可能就叫 `--format`，不得被当成格式探测而抑制注入
    let literal = ocrDelegateArgs(ArrayList<String>(["delegate", "rule", "--", "--format", "json"]), true)
    @Assert(literal.size == 7)
    @Assert(literal[2] == "--")
    @Assert(literal[3] == "--format")   // 原样的字面量
    @Assert(literal[4] == "json")
    @Assert(literal[5] == "--format")   // 追加的格式映射（字面量不算显式格式）
    @Assert(literal[6] == "json")

    // 没给 --json 就不注入（text 是 OCR 自己的默认，不替它改）
    let text = ocrDelegateArgs(ArrayList<String>(["delegate", "preview"]), false)
    @Assert(text.size == 2)
}

@Test
func testOcrSidecarResolutionNeverFallsBackToPath(): Unit {
    // sidecar 必须与正在运行的引擎绑定：CAMBIUM_OCR_BIN → 引擎同目录（可见名/隐藏名）。
    // 绝不回退 PATH：用户 PATH 里的 opencodereview 版本未知，用它等于把委托 schema
    // 交给一个不受控的二进制。这条测试把「PATH 上有同名工具」摆出来，断言它不被调用。
    let base = "/tmp/deepgit-ocr-sidecar-${nowMillis()}"
    let engineDir = base + "/engine"
    let fakeBin = base + "/fakebin"
    ensureDir(engineDir)
    ensureDir(fakeBin)
    let marker = base + "/path-ocr-called"
    let _ = ocrTestSidecar(fakeBin, "opencodereview", "#!/bin/sh\necho called > ${marker}\nexit 0\n")
    let self = ocrTestSidecar(engineDir, "cambium", "#!/bin/sh\nexit 0\n")

    let oldPath = getVariable("PATH")
    match (oldPath) {
        case Some(p) => setVariable("PATH", fakeBin + ":" + p)
        case None => setVariable("PATH", fakeBin)
    }
    try {
        // 引擎同目录没有 sidecar：即使 PATH 上有同名工具，也必须明确失败
        var threw = false
        try {
            let _ = resolveOcrSidecar(None, self, "opencodereview")
        } catch (e: DgError) {
            threw = true
            @Assert(e.code == "OCR_SIDECAR_MISSING")
            @Assert(e.exitCode == 1)
        }
        @Assert(threw)
        @Assert(!fileExists(marker))   // PATH 上的 opencodereview 一次都没被执行

        // 可见名（构建树 / 发行包 / Canopy 布局）
        let visible = ocrTestSidecar(engineDir, "opencodereview", "#!/bin/sh\nexit 0\n")
        @Assert(resolveOcrSidecar(None, self, "opencodereview") == visible)

        // 隐藏名（install.sh 布局：避免覆盖用户 PATH 里的同名工具）
        removePathIfExists(visible)
        let hidden = ocrTestSidecar(engineDir, ".opencodereview", "#!/bin/sh\nexit 0\n")
        @Assert(resolveOcrSidecar(None, self, "opencodereview") == hidden)

        // 显式覆盖永远最高优先（Canopy 单包 / 测试）
        let override = ocrTestSidecar(base + "/override", "ocr", "#!/bin/sh\nexit 0\n")
        @Assert(resolveOcrSidecar(Some(override), self, "opencodereview") == override)

        // 覆盖指向不存在的文件 → 报错，不得悄悄退回同目录那份
        var threwMissing = false
        try {
            let _ = resolveOcrSidecar(Some(base + "/nope"), self, "opencodereview")
        } catch (e: DgError) {
            threwMissing = e.code == "OCR_SIDECAR_MISSING"
        }
        @Assert(threwMissing)

        // 拿不到引擎自身绝对路径 → 明确失败（从 PATH 裸名启动也不猜）
        var threwSelf = false
        try {
            let _ = resolveOcrSidecar(None, "cambium", "opencodereview")
        } catch (e: DgError) {
            threwSelf = e.code == "OCR_SIDECAR_MISSING"
        }
        @Assert(threwSelf)
    } finally {
        match (oldPath) {
            case Some(p) => setVariable("PATH", p)
            case None => setVariable("PATH", "")
        }
        removePathIfExists(base)
    }
}

@Test
func testDendroDelegateForwardsArgvAndExitCodeToSidecar(): Unit {
    // 端到端（进程内）：cmdDendroDelegate 必须把参数逐字交给 sidecar，
    // 并把 sidecar 的退出码原样返回——吞掉非 0 等于把「审查对象有问题」
    // 谎报成「跑成了」。stdout/stderr 的原样回显在进程内捕获不到
    // （仓颉测试无法重定向 stdout），由 __lintDendroDelegateMustNotDropSidecarOutput 钉住。
    let base = "/tmp/deepgit-ocr-delegate-fake-${nowMillis()}"
    ensureDir(base)
    let argvFile = base + "/argv.txt"
    let fake = ocrTestSidecar(base, "opencodereview",
        "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + argvFile + "\nprintf 'FAKE-OUT'\nprintf 'FAKE-ERR' >&2\nexit 7\n")

    let old = getVariable("CAMBIUM_OCR_BIN")
    setVariable("CAMBIUM_OCR_BIN", fake)
    try {
        let ctx = CliContext(ArrayList<String>(["dendro"]))
        ctx.json = true
        let rc = cmdDendroDelegate(ArrayList<String>(["delegate", "preview", "--from", "HEAD~1", "--to", "HEAD"]), ctx)
        @Assert(rc == 7)
        let argv = readFileTextChecked(argvFile).getOrThrow()
        @Assert(argv == "delegate\npreview\n--from\nHEAD~1\n--to\nHEAD\n--format\njson\n")
    } finally {
        match (old) {
            case Some(v) => setVariable("CAMBIUM_OCR_BIN", v)
            case None => setVariable("CAMBIUM_OCR_BIN", "")
        }
        removePathIfExists(base)
    }
}

@Test
func testDendroDelegateTimeoutIsFailureNotPartialResult(): Unit {
    // 超时按失败处理：不得把半份 JSON 当结果（stdout 里写了半份 JSON 时，
    // 消费方唯一的护栏是退出码——但护栏不该是唯一防线）。
    let base = "/tmp/deepgit-ocr-delegate-timeout-${nowMillis()}"
    ensureDir(base)
    let fake = ocrTestSidecar(base, "opencodereview", "#!/bin/sh\nprintf 'PARTIAL-JSON'\nsleep 30\n")
    let old = getVariable("CAMBIUM_OCR_BIN")
    setVariable("CAMBIUM_OCR_BIN", fake)
    try {
        var threw = false
        try {
            let _ = cmdDendroDelegate(ArrayList<String>(["delegate", "preview"]),
                CliContext(ArrayList<String>(["dendro"])), timeoutMs: 400)
        } catch (e: DgError) {
            threw = true
            @Assert(e.code == "OCR_DELEGATE_TIMEOUT")
            @Assert(e.exitCode == 1)
            @Assert(e.message.contains("400"))
        }
        @Assert(threw)
    } finally {
        match (old) {
            case Some(v) => setVariable("CAMBIUM_OCR_BIN", v)
            case None => setVariable("CAMBIUM_OCR_BIN", "")
        }
        removePathIfExists(base)
    }
}

@Test
func testDendroDelegateHelpNeverTouchesTheSidecar(): Unit {
    // --help 必须在解析 sidecar 之前短路：CAMBIUM_OCR_BIN 指向不存在的文件，
    // 仍然能看帮助（否则「包不完整」连怎么用都查不了）。
    let base = "/tmp/deepgit-ocr-delegate-help-${nowMillis()}"
    let old = getVariable("CAMBIUM_OCR_BIN")
    setVariable("CAMBIUM_OCR_BIN", base + "/missing")
    try {
        let ctx = CliContext(ArrayList<String>(["dendro"]))
        // 走完整分发：cmdDendro → cmdDendroDelegate
        @Assert(cmdDendro(ArrayList<String>(["delegate", "--help"]), ctx) == 0)
        @Assert(cmdDendro(ArrayList<String>(["delegate", "help"]), ctx) == 0)
    } finally {
        match (old) {
            case Some(v) => setVariable("CAMBIUM_OCR_BIN", v)
            case None => setVariable("CAMBIUM_OCR_BIN", "")
        }
    }
}

@Test
func __lintDendroDelegateMustNotDropSidecarOutput(): Unit {
    // stdout/stderr 在仓颉测试里捕获不到，只能钉接线：
    //   · 子进程必须是 resolveOcrSidecar 找到的 sidecar（不许裸名走 PATH）
    //   · stdout / stderr 必须原样回显（print(r.stdout) / eprint(r.stderr)）
    //   · 退出码必须原样返回（return r.exitCode），不许映射成 0
    //   · 超时必须走 OCR_DELEGATE_TIMEOUT 错误，不许当成正常输出
    let code = dendroDelegateStrippedSource()
    let body = dendroDelegateFunctionBody(code, "func cmdDendroDelegate(")
    @Assert(body.contains("execCapture(sidecar, args.toArray(), None, timeoutMs)"))
    @Assert(body.contains("print(r.stdout)"))
    @Assert(body.contains("eprint(r.stderr)"))
    @Assert(body.contains("return r.exitCode"))
    @Assert(body.contains("OCR_DELEGATE_TIMEOUT"))
    // 裸名启动 sidecar = 走 PATH，明令禁止
    @Assert(!body.contains("\"opencodereview\""))

    // 定位函数自己不得自带 PATH 兜底：不许调 execCapture / which / 读 PATH
    let resBody = dendroDelegateFunctionBody(code, "func resolveOcrSidecar(")
    @Assert(!resBody.contains("PATH"))
    @Assert(!resBody.contains("execCapture"))
    @Assert(!resBody.contains("which"))
}

/// 造一个带 3 个提交的已注册 git 项目（velocity 用例的夹具）。
func velocityFixtureProject(base: String, name: String): ProjectEntry {
    let repo = base + "/repo"
    ensureDir(repo)
    gitRun(repo, ["init", "-b", "main"], false)
    for (i in 0..3) {
        writeFileAtomic(repo + "/f${i}.txt", "x\n")
        gitRun(repo, ["add", "."], false)
        gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "feat: ${i}"], false)
    }
    let (p, ok) = addProject(repo, name, ArrayList<String>(), "")
    @Assert(ok)
    return p
}

/// 挑一个不会被子串匹配命中的 --weeks 值：`findProjectIn` 最后一级是「项目名包含该串（≥2 字符）且唯一就算命中」
/// （路径子串那一级 2027-01-01 起已拆掉——当时用 `4` 当值，漏登记 VALUE_FLAGS 时 `4` 被解析到某个路径里
/// 恰好含 4 的项目，命令照样成功，负控红不了，实测）。项目名里带着夹具的时间戳：两位数 10..52 里总有一个不在其中。
func opaqueWeeksValue(base: String): Int64 {
    let lower = base.toAsciiLower()
    for (w in 10..53) {
        if (!lower.contains("${w}")) {
            return w
        }
    }
    return 52
}

@Test
func testVelocityCliResolvesProjectAndWeeksFlag(): Unit {
    // --weeks 是带值 flag：不登记进 VALUE_FLAGS 时它的值会被当成项目名 ⇒「未找到项目：<值>」。
    // 这条用例不抓 stdout（进程内没有捕获），钉的是「没抛、退出码对」与用法错误的边界。
    let base = "/tmp/deepgit-velcli-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    try {
        _ = velocityFixtureProject(base, "velcli")
        let ctx = CliContext(ArrayList<String>())
        ctx.quiet = true
        let w = opaqueWeeksValue(base)
        @Assert(w >= 10 && w <= 52)
        @Assert(cmdVelocity(ArrayList<String>(["velcli", "--weeks", "${w}"]), ctx) == 0)
        for (bad in ["0", "1", "53", "abc"]) {
            var code = 0
            try {
                _ = cmdVelocity(ArrayList<String>(["velcli", "--weeks", bad]), ctx)
            } catch (e: DgError) {
                code = e.exitCode
            }
            @Assert(code != 0)     // 越界 / 非整数都是用法错误，不许悄悄夹成 12
        }
        // 不传项目 = 整个项目群（读路径）
        @Assert(cmdVelocity(ArrayList<String>(), ctx) == 0)
        // 读不出的项目（注册的是普通目录）：退出码 1，其余项目照常
        let plain = base + "/plain"
        ensureDir(plain)
        let (_, addedPlain) = addProject(plain, "velplain", ArrayList<String>(), "")
        @Assert(addedPlain)
        let jsonCtx = CliContext(ArrayList<String>())
        jsonCtx.json = true
        jsonCtx.quiet = true
        @Assert(cmdVelocity(ArrayList<String>(["velplain"]), jsonCtx) == 1)
        @Assert(cmdVelocity(ArrayList<String>(["velplain", "velcli"]), jsonCtx) == 1)   // 有一个读不出就是 1
    } finally {
        exitTestHome()
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}

@Test
func testMcpGetVelocityMirrorsCliAndValidatesArgs(): Unit {
    let base = "/tmp/deepgit-velmcp-${nowMillis()}"
    let testHome = base + "-home"
    ensureDir(testHome)
    enterTestHome(testHome)
    func callWith(args: JsonValue): JsonValue {
        return mcpCallTool("get_velocity", args)
    }
    try {
        let p = velocityFixtureProject(base, "velmcp")
        let a = Json.obj()
        Json.set(a, "name", Json.of("velmcp"))
        let r = callWith(a)
        @Assert(!mcpIsError(r))
        let sc = Json.getOr(r, "structuredContent")
        @Assert(Json.boolAt(sc, "ok", false))
        @Assert(Json.intAt(sc, "scanned", 0) == 3)
        @Assert(Json.intAt(sc, "windowWeeks", 0) == VELOCITY_WEEKS)
        // 与 CLI 同一个构造点：键集逐键相同、数值逐键相等（提交是刚打的，两次调用结果一致）
        let cli = velocityPayload(p, "", VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT)
        let scKeys = ArrayList<String>()
        for ((k, _) in Json.asObj(sc).getOrThrow()) { scKeys.add(k) }
        let cliKeys = ArrayList<String>()
        for ((k, _) in Json.asObj(cli).getOrThrow()) { cliKeys.add(k) }
        @Assert(scKeys.size == cliKeys.size)
        for (k in scKeys) { @Assert(cliKeys.contains(k)) }
        @Assert(Json.intAt(sc, "commits28d", 0) == Json.intAt(cli, "commits28d", -1))
        // weeks 窗口参数生效
        let w = Json.obj()
        Json.set(w, "name", Json.of("velmcp"))
        Json.set(w, "weeks", Json.of(6))
        @Assert(Json.intAt(Json.getOr(callWith(w), "structuredContent"), "windowWeeks", 0) == 6)
        @Assert(Json.arrAt(Json.getOr(callWith(w), "structuredContent"), "weeks").size == 6)
        // 严格的整数取参：1.5 / "abc" / 越界 → isError，不许悄悄夹
        let f = Json.obj()
        Json.set(f, "name", Json.of("velmcp"))
        Json.set(f, "weeks", Json.of(1.5))
        @Assert(mcpIsError(callWith(f)))
        let s = Json.obj()
        Json.set(s, "name", Json.of("velmcp"))
        Json.set(s, "weeks", Json.of("abc"))
        @Assert(mcpIsError(callWith(s)))
        let o = Json.obj()
        Json.set(o, "name", Json.of("velmcp"))
        Json.set(o, "weeks", Json.of(53))
        @Assert(mcpIsError(callWith(o)))
        let none = Json.obj()
        Json.set(none, "name", Json.of("no-such-project"))
        @Assert(mcpIsError(callWith(none)))
        // 清单：只读注解 + outputSchema
        var saw = false
        for (t in Json.arrAt(mcpToolList(), "tools")) {
            if (Json.strAt(t, "name", "") == "get_velocity") {
                saw = true
                @Assert(Json.boolAt(Json.getOr(t, "annotations"), "readOnlyHint", false))
                @Assert(Json.has(t, "outputSchema"))
            }
        }
        @Assert(saw)
    } finally {
        exitTestHome()
        removePathIfExists(testHome)
        removePathIfExists(base)
    }
}
