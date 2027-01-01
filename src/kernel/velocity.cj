// 速度追踪（ROADMAP 1.2）：按周 / 按月的提交速率与趋势。
//
// 引擎 AI 无关：这里只回答「过去 N 周每周提交了几次、环比如何」，判断与表达由上层完成。
// 分桶是纯函数（「今天」由调用方给，判据注入固定日期），窗口内的作者时间用一次 `git log` 取。
// 不写任何文件；不改进度库。
//
// 口径（都是刻意的，改之前先读）：
// - **按作者本地日历日分桶**（`%aI` 的日期部分）：23:50 提交的算那一天，与 `commitActivity` 同口径。
// - **`--all`**：所有 ref 上的提交都算（特性分支上的工作也是工作）。只看 HEAD 的话，
//   在 main 上打开面板、活都在 dev 上干的项目会显示成「几周没动」。
// - **合并提交照算**：与 `commitCount`（`rev-list --count HEAD`）、`commitActivity` 一致，三处同一个数。
// - **本周期恒标 `partial`**：本周 / 本月 / 今天还没过完，和完整周期不可比；消费方据此别把它画成「暴跌」。
// - **速率只用完整周期算**：`perWeek` = 完整周之和 ÷ 完整周数；`perMonth` 同理。
// - 未知一律 -1，不是 0（读不出仓库 ≠ 没有提交）；窗口外的提交（时钟超前的、早于窗口的）计入 `outsideWindow` 披露。
package cambium.kernel

import std.collection.*
import std.convert.*
import std.math.*
import std.unittest.*
import std.unittest.testmacro.*
import cambium.util.*

/// 周数 / 月数 / 逐日天数（payload 的 weeks / months / perDay 长度都从它来）。
public let VELOCITY_WEEKS: Int64 = 12
public let VELOCITY_MONTHS: Int64 = 6
public let VELOCITY_DAYS: Int64 = 28

/// 单次扫描的提交条数上限（超出即 truncated=true 并披露）。窗口是 6 个月，正常项目远到不了。
public let VELOCITY_SCAN_LIMIT: Int64 = 20000

/// 取数回看天数：要盖住周窗口（含上一个 28 天周期的对比、以及最早那个 ISO 周的周一最多再早 6 天），
/// 下限 220 天是为了盖住 6 个自然月（最早那个月从 1 号算起，最长 31 + 5×31 = 186 天）。
public func velocityLookbackDays(weeks: Int64): Int64 {
    let forWeeks = weeks * 7 + 70
    return if (forWeeks > 220) { forWeeks } else { 220 }
}

// ------------------------------ ISO 周 ------------------------------

/// 1970-01-01 是周四 ⇒ (d + 3) % 7 给出周一为 0 的星期几。
func isoWeekday(d: Int64): Int64 {
    return (d + 3) % 7
}

/// ISO 8601 周键：`YYYY-Www`。周年按「含 1 月 4 日的那一周」算，所以跨年周的年份可能和日期的年份不同
/// （2027-01-01 是周五，属于 2026-W53；2019-12-30 是周一，属于 2020-W01）。
public func isoWeekKey(date: String): String {
    let d = epochDays(date)
    let thu = d - isoWeekday(d) + 3                      // 本周的周四决定周年
    let thuDate = epochDaysToDate(thu)
    let isoYear = Int64.parse(thuDate[0..4])
    // 第 1 周是含 1 月 4 日的那一周：它的周四才是周数的锚点——1 月 4 日本身不一定是周四
    //（2026-01-04 是周日，第 1 周的周四是 01-01）。拿 01-04 当锚点会把 2026 年最后一周算成 W52，实际是 W53。
    let jan4 = epochDays("${isoYear}-01-04")
    let firstThu = jan4 - isoWeekday(jan4) + 3
    let week = (thu - firstThu) / 7 + 1
    return "${isoYear}-W${pad2(week)}"
}

/// date 所在 ISO 周的周一日期。
public func isoWeekStart(date: String): String {
    let d = epochDays(date)
    return epochDaysToDate(d - isoWeekday(d))
}

// ------------------------------ 分桶 ------------------------------

/// 趋势判定：环比 ±10% 以内算平；一边为 0 另一边不为 0 是确定的上 / 下。
public func velocityTrend(cur: Int64, prev: Int64): String {
    if (prev == 0) {
        return if (cur == 0) { "flat" } else { "up" }
    }
    if (cur == 0) {
        return "down"
    }
    let ratio = Float64(cur) / Float64(prev)
    if (ratio >= 1.1) {
        return "up"
    } else if (ratio <= 0.9) {
        return "down"
    }
    return "flat"
}

func round1(v: Float64): Float64 {
    return floor((v * 10.0) + 0.5) / 10.0
}

/// 分桶结果。数值字段在「读不出仓库」时为 -1（未知），消费方不得回落成 0。
public class VelocityReport {
    public let today: String
    public let weeks: ArrayList<(String, String, String, Int64, Bool)>    // (key, start, end, commits, partial)
    public let months: ArrayList<(String, Int64, Bool)>                    // (key, commits, partial)
    public let perDay: ArrayList<(String, Int64, Bool)>                    // (date, commits, partial)
    public let commits7d: Int64
    public let prev7d: Int64
    public let commits28d: Int64
    public let prev28d: Int64
    public let perWeek: Float64      // 完整周均值（一位小数）
    public let perMonth: Float64     // 完整月均值（一位小数）
    public let activeDays28d: Int64
    public let scanned: Int64
    public let outsideWindow: Int64
    public let truncated: Bool

    public init(today: String, weeks: ArrayList<(String, String, String, Int64, Bool)>,
        months: ArrayList<(String, Int64, Bool)>, perDay: ArrayList<(String, Int64, Bool)>,
        commits7d: Int64, prev7d: Int64, commits28d: Int64, prev28d: Int64,
        perWeek: Float64, perMonth: Float64, activeDays28d: Int64,
        scanned: Int64, outsideWindow: Int64, truncated: Bool) {
        this.today = today
        this.weeks = weeks
        this.months = months
        this.perDay = perDay
        this.commits7d = commits7d
        this.prev7d = prev7d
        this.commits28d = commits28d
        this.prev28d = prev28d
        this.perWeek = perWeek
        this.perMonth = perMonth
        this.activeDays28d = activeDays28d
        this.scanned = scanned
        this.outsideWindow = outsideWindow
        this.truncated = truncated
    }
}

/// 把窗口内每个提交的作者本地日期（YYYY-MM-DD）分桶。「今天」与周窗口长度由调用方给。
/// 形状不对的日期行（git 输出被掐断、编码问题）按「窗口外」计，不砖整份报告。
public func velocityReport(dates: ArrayList<String>, today: String, truncated: Bool, lookbackDays: Int64, weekCount: Int64): VelocityReport {
    let td = epochDays(today)
    let firstKept = td - lookbackDays
    let perDayCount = HashMap<String, Int64>()
    var outside = 0
    for (raw in dates) {
        let s = raw.trimAscii()
        if (s.size >= 10) {
            let date = s[0..10]
            // 只认真是日历上的一天（往返恒等），坏行不进桶
            if (epochDaysToDate(epochDays(date)) == date) {
                let d = epochDays(date)
                if (d >= firstKept && d <= td) {
                    perDayCount[date] = (perDayCount.get(date) ?? 0) + 1
                    continue
                }
            }
        }
        outside += 1
    }
    func count(d: Int64): Int64 {
        return perDayCount.get(epochDaysToDate(d)) ?? 0
    }
    func sum(from: Int64, to: Int64): Int64 {
        var n = 0
        var d = from
        while (d <= to) {
            n += count(d)
            d += 1
        }
        return n
    }
    // 周：最早 → 本周
    let thisWeekStart = td - isoWeekday(td)
    let weekRows = ArrayList<(String, String, String, Int64, Bool)>()
    var completeWeeks = 0
    for (i in 0..weekCount) {
        let start = thisWeekStart - 7 * (weekCount - 1 - i)
        let key = isoWeekKey(epochDaysToDate(start))
        let c = sum(start, start + 6)
        let w: (String, String, String, Int64, Bool) = (key, epochDaysToDate(start), epochDaysToDate(start + 6), c, i == weekCount - 1)
        weekRows.add(w)
        if (i < weekCount - 1) {
            completeWeeks += c
        }
    }
    // 月：最早 → 本月（按年月往回数）
    let months = ArrayList<(String, Int64, Bool)>()
    var completeMonths = 0
    var y = Int64.parse(today[0..4])
    var m = Int64.parse(today[5..7])
    for (i in 0..(VELOCITY_MONTHS - 1)) {      // 退到最早的月
        m -= 1
        if (m < 1) {
            m = 12
            y -= 1
        }
    }
    for (i in 0..VELOCITY_MONTHS) {
        let key = "${y}-${pad2(m)}"
        let start = epochDays("${key}-01")
        var ny = y
        var nm = m + 1
        if (nm > 12) {
            nm = 1
            ny += 1
        }
        let end = epochDays("${ny}-${pad2(nm)}-01") - 1
        let c = sum(start, end)
        let mth: (String, Int64, Bool) = (key, c, i == VELOCITY_MONTHS - 1)
        months.add(mth)
        if (i < VELOCITY_MONTHS - 1) {
            completeMonths += c
        }
        m += 1
        if (m > 12) {
            m = 1
            y += 1
        }
    }
    // 逐日：最早 → 今天
    let perDay = ArrayList<(String, Int64, Bool)>()
    var active = 0
    for (i in 0..VELOCITY_DAYS) {
        let d = td - (VELOCITY_DAYS - 1 - i)
        let c = count(d)
        let day: (String, Int64, Bool) = (epochDaysToDate(d), c, d == td)
        perDay.add(day)
        if (c > 0) {
            active += 1
        }
    }
    let c7 = sum(td - 6, td)
    let p7 = sum(td - 13, td - 7)
    let c28 = sum(td - 27, td)
    let p28 = sum(td - 55, td - 28)
    return VelocityReport(today, weekRows, months, perDay, c7, p7, c28, p28,
        round1(Float64(completeWeeks) / Float64(weekCount - 1)),
        round1(Float64(completeMonths) / Float64(VELOCITY_MONTHS - 1)),
        active, dates.size, outside, truncated)
}

// ------------------------------ JSON（唯一构造点） ------------------------------

/// 速率 / 趋势的 JSON 出口只有这一处：CLI `velocity --json` 与 MCP `get_velocity` 都调它。
/// 键集恒定——读不出仓库时数值字段是 -1、数组为空、trend 为 "unknown"，键一个不少
/// （键集随数据漂移 = 消费方只能靠「有没有这个键」反推故障，不变量 149 同族）。
public func velocityJson(report: VelocityReport, weeks: Int64, scanLimit: Int64, error: String): JsonValue {
    let o = Json.obj()
    Json.set(o, "today", Json.of(report.today))
    Json.set(o, "error", Json.of(error))
    let wa = ArrayList<JsonValue>()
    for ((k, s, e, c, partial) in report.weeks) {
        let w = Json.obj()
        Json.set(w, "key", Json.of(k))
        Json.set(w, "start", Json.of(s))
        Json.set(w, "end", Json.of(e))
        Json.set(w, "commits", Json.of(c))
        Json.set(w, "partial", Json.of(partial))
        wa.add(w)
    }
    Json.set(o, "weeks", JArr(wa))
    let ma = ArrayList<JsonValue>()
    for ((k, c, partial) in report.months) {
        let m = Json.obj()
        Json.set(m, "key", Json.of(k))
        Json.set(m, "commits", Json.of(c))
        Json.set(m, "partial", Json.of(partial))
        ma.add(m)
    }
    Json.set(o, "months", JArr(ma))
    let da = ArrayList<JsonValue>()
    for ((d, c, partial) in report.perDay) {
        let x = Json.obj()
        Json.set(x, "date", Json.of(d))
        Json.set(x, "commits", Json.of(c))
        Json.set(x, "partial", Json.of(partial))
        da.add(x)
    }
    Json.set(o, "perDay", JArr(da))
    Json.set(o, "commits7d", Json.of(report.commits7d))
    Json.set(o, "prev7d", Json.of(report.prev7d))
    Json.set(o, "change7d", Json.of(report.commits7d - report.prev7d))
    Json.set(o, "trend7d", Json.of(velocityTrend(report.commits7d, report.prev7d)))
    Json.set(o, "commits28d", Json.of(report.commits28d))
    Json.set(o, "prev28d", Json.of(report.prev28d))
    Json.set(o, "change28d", Json.of(report.commits28d - report.prev28d))
    Json.set(o, "trend28d", Json.of(velocityTrend(report.commits28d, report.prev28d)))
    Json.set(o, "perWeek", Json.of(report.perWeek))
    Json.set(o, "perMonth", Json.of(report.perMonth))
    Json.set(o, "activeDays28d", Json.of(report.activeDays28d))
    Json.set(o, "windowWeeks", Json.of(weeks))
    Json.set(o, "windowMonths", Json.of(VELOCITY_MONTHS))
    Json.set(o, "windowDays", Json.of(VELOCITY_DAYS))
    Json.set(o, "scope", Json.of("all-refs"))
    Json.set(o, "scanned", Json.of(report.scanned))
    Json.set(o, "scanLimit", Json.of(scanLimit))
    Json.set(o, "truncated", Json.of(report.truncated))
    Json.set(o, "outsideWindow", Json.of(report.outsideWindow))
    return o
}

/// 读不出仓库时的同一份键集：数值 -1、数组空、trend "unknown"、error 带原因。
public func velocityJsonUnreadable(weeks: Int64, scanLimit: Int64, reason: String): JsonValue {
    let empty = velocityReport(ArrayList<String>(), "1970-01-01", false, 0, weeks)
    let o = velocityJson(empty, weeks, scanLimit, reason)
    Json.set(o, "weeks", JArr(ArrayList<JsonValue>()))
    Json.set(o, "months", JArr(ArrayList<JsonValue>()))
    Json.set(o, "perDay", JArr(ArrayList<JsonValue>()))
    Json.set(o, "today", Json.of(""))
    Json.set(o, "commits7d", Json.of(-1))
    Json.set(o, "prev7d", Json.of(-1))
    Json.set(o, "change7d", Json.of(-1))
    Json.set(o, "trend7d", Json.of("unknown"))
    Json.set(o, "commits28d", Json.of(-1))
    Json.set(o, "prev28d", Json.of(-1))
    Json.set(o, "change28d", Json.of(-1))
    Json.set(o, "trend28d", Json.of("unknown"))
    Json.set(o, "perWeek", Json.of(-1.0))
    Json.set(o, "perMonth", Json.of(-1.0))
    Json.set(o, "activeDays28d", Json.of(-1))
    Json.set(o, "scanned", Json.of(-1))
    Json.set(o, "outsideWindow", Json.of(-1))
    return o
}

/// 窗口内每个提交的作者本地日期（`git log --all --format=%aI`，一次调用）。
/// 返回 (读到没, dates, 是否截断, git 的错误输出)。多取一条只为判截断，不进结果。
func collectVelocityDates(path: String, today: String, weeks: Int64, scanLimit: Int64): (Bool, ArrayList<String>, Bool, String) {
    let since = epochDaysToDate(epochDays(today) - velocityLookbackDays(weeks)) + "T00:00:00"
    let r = gitTry(path, ["log", "--all", "--since=${since}", "--format=%aI", "-n", "${scanLimit + 1}"])
    if (!r.ok()) {
        return (false, ArrayList<String>(), false, oneLine(r.stderr))
    }
    let dates = ArrayList<String>()
    var truncated = false
    for (line in r.stdout.split("\n")) {
        if (!line.trimAscii().isEmpty()) {
            // 多取到的那一条只用来判截断，不进结果
            if (dates.size >= scanLimit) {
                truncated = true
            } else {
                dates.add(line)
            }
        }
    }
    return (true, dates, truncated, "")
}

/// 单项目速度报告（CLI 与 MCP 共用的入口）。`today` 为空串时取本地今天。
public func velocityPayload(p: ProjectEntry, todayIn: String, weeks: Int64, scanLimit: Int64): JsonValue {
    let o = Json.obj()
    Json.set(o, "project", Json.of(p.name))
    let today = if (todayIn.isEmpty()) { dateFromToday(0) } else { todayIn }
    let inside = gitTry(p.path, ["rev-parse", "--is-inside-work-tree"])
    if (p.kind != "git" || !inside.ok() || inside.stdout.trimAscii() != "true") {
        Json.set(o, "ok", Json.of(false))
        Json.set(o, "branch", Json.of(""))
        let body = velocityJsonUnreadable(weeks, scanLimit,
            pickText("not a readable git repository: ${p.path}", "不是可读的 git 仓库：${p.path}"))
        for ((k, v) in Json.asObj(body).getOrThrow()) {
            Json.set(o, k, v)
        }
        return o
    }
    Json.set(o, "ok", Json.of(true))
    Json.set(o, "branch", Json.of(currentBranch(p.path)))
    let (got, dates, truncated, gitErr) = collectVelocityDates(p.path, today, weeks, scanLimit)
    if (got) {
        let rep = velocityReport(dates, today, truncated, velocityLookbackDays(weeks), weeks)
        let body = velocityJson(rep, weeks, scanLimit, "")
        for ((k, v) in Json.asObj(body).getOrThrow()) {
            Json.set(o, k, v)
        }
    } else {
        // git 自己没答上来（对象库损坏等）：整份按「未知」发，不拿旧事实凑数
        Json.set(o, "ok", Json.of(false))
        let body = velocityJsonUnreadable(weeks, scanLimit,
            pickText("git log failed: ${gitErr}", "git log 失败：${gitErr}"))
        for ((k, v) in Json.asObj(body).getOrThrow()) {
            Json.set(o, k, v)
        }
    }
    return o
}

/// 文本视图（人读，按全局语言取词）：一行摘要 + 每周一行 ASCII 条（`*` = 本周期还没过完）。
public func velocityText(o: JsonValue): String {
    let zh = pickText("en", "zh") == "zh"
    let name = Json.strAt(o, "project", "?")
    if (!Json.boolAt(o, "ok", false)) {
        let err = Json.strAt(o, "error", "")
        let prefix = if (zh) { "读不出速度：" } else { "velocity unavailable: " }
        return "${name}: ${prefix}${err}"
    }
    let sb = StringBuilder()
    let c28 = Json.intAt(o, "commits28d", 0)
    let perWeek = Json.numAt(o, "perWeek", 0.0)
    let mark = trendMark(Json.strAt(o, "trend7d", "unknown"))
    let ch7 = Json.intAt(o, "change7d", 0)
    let pw = fmt1(perWeek)
    let summary = if (zh) {
        "近 28 天 ${c28} 次提交（每周 ${pw}）· 7 天环比 ${mark} ${ch7}"
    } else {
        "last 28d ${c28} commits (${pw}/week) · 7d ${mark} ${ch7}"
    }
    sb.append("${name} · ${Json.strAt(o, "branch", "?")} · ${summary}\n")
    var top = 1
    for (w in Json.arrAt(o, "weeks")) {
        let c = Json.intAt(w, "commits", 0)
        if (c > top) {
            top = c
        }
    }
    for (w in Json.arrAt(o, "weeks")) {
        let c = Json.intAt(w, "commits", 0)
        let bars = c * 20 / top
        sb.append("  ${Json.strAt(w, "key", "")}")
        if (Json.boolAt(w, "partial", false)) {
            sb.append("*")
        }
        sb.append(" ")
        for (_ in 0..bars) {
            sb.append("#")
        }
        sb.append(" ${c}\n")
    }
    if (Json.boolAt(o, "truncated", false)) {
        let lim = Json.intAt(o, "scanLimit", 0)
        sb.append(if (zh) { "  （只统计了最近 ${lim} 个提交）\n" } else { "  (only the latest ${lim} commits counted)\n" })
    }
    return sb.toString()
}

/// 一位小数的定点文本（仓颉 Float64 的 ToString 是定点 6 位，给人看太吵）。
func fmt1(v: Float64): String {
    let neg = v < 0.0
    let t = Int64(round((if (neg) { -v } else { v }) * 10.0))
    let sign = if (neg) { "-" } else { "" }
    return "${sign}${t / 10}.${t % 10}"
}

func trendMark(t: String): String {
    match (t) {
        case "up" => return "^"
        case "down" => return "v"
        case "flat" => return "="
        case _ => return "?"
    }
}

// ------------------------------ 测试 ------------------------------

@Test
func testIsoWeekKeyBoundaries(): Unit {
    // 周年按「含 1 月 4 日的那一周」算：跨年周的年份可能和日期的年份不同
    @Assert(isoWeekKey("2027-01-01") == "2026-W53")     // 周五
    @Assert(isoWeekKey("2021-01-01") == "2020-W53")     // 周五
    @Assert(isoWeekKey("2019-12-30") == "2020-W01")     // 周一
    @Assert(isoWeekKey("2024-12-30") == "2025-W01")     // 周一
    @Assert(isoWeekKey("2020-12-31") == "2020-W53")     // 周四
    @Assert(isoWeekKey("1970-01-01") == "1970-W01")     // 周四
    @Assert(isoWeekKey("2026-12-31") == "2026-W53")
    @Assert(isoWeekStart("2027-01-01") == "2026-12-28") // 周一
    @Assert(isoWeekStart("2019-12-30") == "2019-12-30")
}

@Test
func testVelocityTrendRules(): Unit {
    @Assert(velocityTrend(5, 4) == "up")
    @Assert(velocityTrend(11, 10) == "up")
    @Assert(velocityTrend(10, 10) == "flat")
    @Assert(velocityTrend(10, 11) == "flat")
    @Assert(velocityTrend(4, 5) == "down")
    @Assert(velocityTrend(0, 0) == "flat")
    @Assert(velocityTrend(3, 0) == "up")
    @Assert(velocityTrend(0, 3) == "down")
}

/// 固定「今天」= 2026-12-31（周四，属于 2026-W53；本月 2026-12）。
func velocityFixture(): ArrayList<String> {
    let dates = ArrayList<String>()
    for (_ in 0..3) { dates.add("2026-12-31") }        // 今天：partial 周 / 月 / 日
    for (_ in 0..2) { dates.add("2026-12-30") }
    dates.add("2026-12-27")                             // 上个 ISO 周的末日；但落在「近 7 天」（12-25..12-31）里
    for (_ in 0..5) { dates.add("2026-12-24") }         // W52
    dates.add("2026-12-18")                             // 13 天前：prev7d 的末日
    for (_ in 0..4) { dates.add("2026-12-04") }         // 27 天前：28 天窗口的第一天
    for (_ in 0..7) { dates.add("2026-12-03") }         // 28 天前：prev28d 的末日
    for (_ in 0..2) { dates.add("2026-11-06") }         // 55 天前：prev28d 的第一天
    dates.add("2026-11-05")                             // 56 天前：出了 prev28d，仍在 12 周 / 6 月内
    dates.add("2026-07-01")                             // 最早那个月（2026-07）的 1 号
    dates.add("2025-01-01")                             // 窗口外（太早）
    dates.add("2027-06-01")                             // 窗口外（时钟超前）
    dates.add("garbage")                                // 坏行
    return dates
}

@Test
func testVelocityReportBucketsOnFixedBoundaries(): Unit {
    let dates = velocityFixture()
    let rep = velocityReport(dates, "2026-12-31", false, velocityLookbackDays(VELOCITY_WEEKS), VELOCITY_WEEKS)
    // 周窗口：最早一周 = 本周（12-28 起）往回 11 周
    @Assert(rep.weeks.size == VELOCITY_WEEKS)
    @Assert(rep.weeks[11] == ("2026-W53", "2026-12-28", "2027-01-03", 5, true))      // 3 + 2
    @Assert(rep.weeks[10] == ("2026-W52", "2026-12-21", "2026-12-27", 6, false))     // 1 + 5
    @Assert(rep.weeks[9] == ("2026-W51", "2026-12-14", "2026-12-20", 1, false))      // 12-18
    @Assert(rep.weeks[8] == ("2026-W50", "2026-12-07", "2026-12-13", 0, false))
    @Assert(rep.weeks[7] == ("2026-W49", "2026-11-30", "2026-12-06", 11, false))     // 4 + 7
    @Assert(rep.weeks[0] == ("2026-W42", "2026-10-12", "2026-10-18", 0, false))
    var total = 0
    for ((_, _, _, c, _) in rep.weeks) { total += c }
    @Assert(total == 26)                         // 12 月的 23 + 11-06×2 + 11-05（都在 W42..W53 里）；07-01 在周窗口之外
    // 月窗口：2026-07 … 2026-12
    @Assert(rep.months.size == VELOCITY_MONTHS)
    @Assert(rep.months[5] == ("2026-12", 23, true))
    @Assert(rep.months[4] == ("2026-11", 3, false))   // 11-06 ×2 + 11-05
    @Assert(rep.months[0] == ("2026-07", 1, false))
    // 逐日：28 天，今天 partial
    @Assert(rep.perDay.size == VELOCITY_DAYS)
    @Assert(rep.perDay[27] == ("2026-12-31", 3, true))
    @Assert(rep.perDay[0] == ("2026-12-04", 4, false))
    // 环比：7 天 = 12-25..12-31 → 3+2+1 = 6；上一个 7 天 = 12-18..12-24 → 1+5 = 6
    @Assert(rep.commits7d == 6)
    @Assert(rep.prev7d == 6)
    // 28 天 = 12-04..12-31 → 4+1+5+1+2+3 = 16；上一个 28 天 = 11-06..12-03 → 2+7 = 9
    @Assert(rep.commits28d == 16)
    @Assert(rep.prev28d == 9)
    @Assert(rep.activeDays28d == 6)              // 12-04、12-18、12-24、12-27、12-30、12-31
    // 速率只用完整周期：11 个完整周共 21 次 → 1.9/周；5 个完整月共 4 次 → 0.8/月
    @Assert(rep.perWeek == 1.9)
    @Assert(rep.perMonth == 0.8)
    @Assert(rep.scanned == dates.size)
    @Assert(rep.outsideWindow == 3)              // 2025-01-01、2027-06-01、garbage
    @Assert(!rep.truncated)
}

@Test
func testVelocityReportHonoursWeekWindow(): Unit {
    // weeks 参数决定周桶的个数；月窗口与逐日窗口不随它变
    let rep = velocityReport(velocityFixture(), "2026-12-31", false, velocityLookbackDays(4), 4)
    @Assert(rep.weeks.size == 4)
    @Assert(rep.weeks[0][0] == "2026-W50")
    @Assert(rep.weeks[3][0] == "2026-W53")
    @Assert(rep.months.size == VELOCITY_MONTHS)
    @Assert(rep.perDay.size == VELOCITY_DAYS)
    // 速率只用完整周期：W50 0 + W51 1 + W52 6 = 7 → 7/3 = 2.3/周
    @Assert(rep.perWeek == 2.3)
    @Assert(rep.perMonth == 0.8)
}

@Test
func testVelocityJsonKeySetIsConstantAcrossReadability(): Unit {
    // 键集不得随数据变化：健康态与读不出仓库的键集必须相同（error 两边都有）
    let rep = velocityReport(velocityFixture(), "2026-12-31", false, velocityLookbackDays(VELOCITY_WEEKS), VELOCITY_WEEKS)
    let healthy = velocityJson(rep, VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT, "")
    let bad = velocityJsonUnreadable(VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT, "x")
    let hk = sortedKeys(healthy)
    let bk = sortedKeys(bad)
    @Assert(hk == bk)
    @Assert(Json.has(bad, "error"))
    // 未知的数值是 -1，不是 0
    @Assert(Json.intAt(bad, "commits28d", 0) == -1)
    @Assert(Json.numAt(bad, "perWeek", 0.0) == -1.0)
    @Assert(Json.strAt(bad, "trend7d", "") == "unknown")
    @Assert(Json.arrAt(bad, "weeks").size == 0)
    // 健康态：每个周桶 5 个键、月桶 3 个、日桶 3 个；本周 / 本月 / 今天标 partial
    let w = Json.arrAt(healthy, "weeks")
    @Assert(w.size == VELOCITY_WEEKS)
    @Assert(!Json.boolAt(w[10], "partial", true))
    @Assert(Json.boolAt(w[11], "partial", false))
    @Assert(sortedKeys(w[0]) == "commits,end,key,partial,start")
    @Assert(sortedKeys(Json.arrAt(healthy, "months")[0]) == "commits,key,partial")
    @Assert(sortedKeys(Json.arrAt(healthy, "perDay")[0]) == "commits,date,partial")
    @Assert(Json.strAt(healthy, "scope", "") == "all-refs")
}

/// JSON 对象的键按字典序排成一行（比较键集用）。插入排序：仓颉 Array.sort 要比较器，lambda 在本版本不可靠。
func sortedKeys(o: JsonValue): String {
    let keys = ArrayList<String>()
    for ((k, _) in Json.asObj(o).getOrThrow()) {
        keys.add(k)
    }
    for (i in 1..keys.size) {
        let key = keys[i]
        var j = i - 1
        while (j >= 0 && keys[j] > key) {
            keys[j + 1] = keys[j]
            j -= 1
        }
        keys[j + 1] = key
    }
    return joinStrings(keys.toArray(), ",")
}

@Test
func testVelocityReportAcrossYearBoundaryKeepsIsoWeeks(): Unit {
    // 今天是 2027-01-01：本周从 2026-12-28 开始，键是 2026-W53——不是 2027-W01
    let dates = ArrayList<String>(["2027-01-01", "2026-12-28", "2026-12-27"])
    let rep = velocityReport(dates, "2027-01-01", false, velocityLookbackDays(VELOCITY_WEEKS), VELOCITY_WEEKS)
    @Assert(rep.weeks[11] == ("2026-W53", "2026-12-28", "2027-01-03", 2, true))
    @Assert(rep.weeks[10] == ("2026-W52", "2026-12-21", "2026-12-27", 1, false))
    @Assert(rep.months[5] == ("2027-01", 1, true))     // 1 月只有今天，但月窗口要往回到 2026-08
    @Assert(rep.months[0] == ("2026-08", 0, false))
    @Assert(rep.months[4] == ("2026-12", 2, false))
}

@Test
func testVelocityPayloadOnRealRepoDisclosesTruncation(): Unit {
    let base = "/tmp/deepgit-vel-${nowMillis()}"
    let repo = base + "/repo"
    ensureDir(repo)
    gitRun(repo, ["init", "-b", "main"], false)
    for (i in 0..5) {
        writeFileAtomic(repo + "/f${i}.txt", "x\n")
        gitRun(repo, ["add", "."], false)
        gitRun(repo, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "feat: ${i}"], false)
    }
    try {
        let p = ProjectEntry("p_vel", "vel", repo, "git", "", nowIso(), ArrayList<String>(), false)
        let full = velocityPayload(p, "", VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT)
        @Assert(Json.boolAt(full, "ok", false))
        @Assert(Json.intAt(full, "scanned", 0) == 5)
        @Assert(!Json.boolAt(full, "truncated", true))
        @Assert(Json.intAt(full, "commits7d", 0) == 5)
        @Assert(Json.strAt(full, "trend7d", "") == "up")      // 上一个 7 天没有提交
        @Assert(Json.strAt(full, "branch", "") == "main")
        @Assert(Json.intAt(full, "outsideWindow", 0) == 0)
        // 上限 3：只数了 3 条，且必须披露
        let cut = velocityPayload(p, "", VELOCITY_WEEKS, 3)
        @Assert(Json.boolAt(cut, "truncated", false))
        @Assert(Json.intAt(cut, "scanned", 0) == 3)
        @Assert(Json.intAt(cut, "scanLimit", 0) == 3)
        // 非 git 目录：ok=false，键集不变，数值 -1
        let notRepo = ProjectEntry("p_nr", "nr", base, "git", "", nowIso(), ArrayList<String>(), false)
        let bad = velocityPayload(notRepo, "", VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT)
        @Assert(!Json.boolAt(bad, "ok", true))
        @Assert(Json.intAt(bad, "commits7d", 0) == -1)
        @Assert(Json.strAt(bad, "error", "") != "")
        @Assert(sortedKeys(full) == sortedKeys(bad))
        // kind=dir 的项目同样如实报「读不出」，不拿空序列冒充「没有提交」
        let dirP = ProjectEntry("p_dir", "dir", repo, "dir", "", nowIso(), ArrayList<String>(), false)
        @Assert(!Json.boolAt(velocityPayload(dirP, "", VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT), "ok", true))
    } finally {
        removePathIfExists(base)
    }
}

@Test
func testVelocityTextUsesAsciiBarsAndMarksPartialWeek(): Unit {
    let rep = velocityReport(ArrayList<String>(["2026-12-31", "2026-12-24", "2026-12-24"]), "2026-12-31", false, velocityLookbackDays(VELOCITY_WEEKS), VELOCITY_WEEKS)
    let o = Json.obj()
    Json.set(o, "project", Json.of("demo"))
    Json.set(o, "ok", Json.of(true))
    Json.set(o, "branch", Json.of("dev"))
    for ((k, v) in Json.asObj(velocityJson(rep, VELOCITY_WEEKS, VELOCITY_SCAN_LIMIT, "")).getOrThrow()) {
        Json.set(o, k, v)
    }
    let t = velocityText(o)
    @Assert(t.contains("demo · dev"))
    @Assert(t.contains("2026-W52 #################### 2"))
    @Assert(t.contains("2026-W53* ########## 1"))      // 本周标 *，条长按比例
    @Assert(!t.contains("▇"))                            // 不拿 Unicode 当图标
}


