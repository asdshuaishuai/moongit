// 时间工具：格式化、解析、相对时间、天数差。
//
// 设计取舍：ISO 字符串的时间显示采用「字符串切片」而非时区换算——git 提交时间
// 由提交者时区决定，忠实显示原始值比转成本地时间更有意义。
package cambium.util

import std.collection.*
import std.convert.*
import std.time.*
import std.unittest.*
import std.unittest.testmacro.*

public func nowIso(): String {
    return DateTime.now().toString()
}

/// 解析 ISO-8601（宽松）：返回毫秒时间戳
public func parseIsoMillis(s: String): Option<Int64> {
    try {
        let dt = DateTime.parse(s)
        return Some(dt.toUnixTimeStamp().toMilliseconds())
    } catch (e: Exception) {
        return None
    }
}

/// 判断 [0, idx) 是否落在合法的 UTF-8 字符边界上。
/// 仓颉的 String 是字节序列，切片点必须正好是某个字符的起始字节，
/// 否则 `s[..n]` 抛 "Invalid utf8 byte sequence"。
/// ISO 时间串的固定位置（0/4/7/10/11/16）只有在前面全是 ASCII 时才成立；
/// 只要有一个多字节字符插进来，后面所有固定偏移都可能劈开字符。
func isUtf8Boundary(s: String, idx: Int64): Bool {
    if (idx <= 0 || idx >= s.size) {
        return idx == 0 || idx == s.size
    }
    let b = s.toArray()[idx]
    // 起始字节：0xxxxxxx(ASCII) 或 110xxxxx(2 字节) 或 1110xxxx(3 字节) 或 11110xxx(4 字节)
    return (b & 0xC0u8) != 0x80u8
}

/// 本地 "YYYY-MM-DD HH:mm"（基于 ISO 字符串切片，不做时区换算）
public func formatDateTime(iso: String): String {
    let s = iso.trimAscii()
    if (s.size < 16) {
        return "-"
    }
    // ⚠️ 边界检查必须排在**所有**切片之前，包括下面 s[4..5] / s[7..8] 这两次单字节切片。
    // 它们的切点同样可能落在续字节上：串 "2026-1中-01T..." 的第 7 字节是「中」的
    // 第二个续字节，s[7..8] 切出来的单字节不是合法 UTF-8，仓颉当场抛
    // "Invalid utf8 byte sequence" —— 连「返回 -」都走不到。
    //
    // 旧实现只查长度和第 4/7 位是不是 "-"，然后无条件切 [..10] 和 [11..16]，
    // 串里只要有一个多字节字符插在切点之前就崩掉整个命令。
    // 实测 journal.jsonl 里 at="2026-10-01T03:4中"（第 15 字节起是汉字），
    // `cambium journal` 报「内部错误：Invalid utf8 byte sequence」exit 1。
    // journal.jsonl 是面向用户的可读文件，还被 post-commit 钩子持续追加。
    for (k in [4, 5, 7, 8, 10, 11, 16]) {
        if (!isUtf8Boundary(s, k)) {
            return "-"
        }
    }
    if (s[4..5] != "-" || s[7..8] != "-") {
        return "-"
    }
    return s[..10] + " " + s[11..16]
}

public func formatDateOnly(iso: String): String {
    let s = iso.trimAscii()
    if (s.size < 10) {
        return "-"
    }
    // 同上：[..10] 也可能劈开字符
    if (!isUtf8Boundary(s, 10)) {
        return "-"
    }
    return s[..10]
}

/// 距今毫秒数（正数表示过去）
public func millisSince(iso: String): Int64 {
    match (parseIsoMillis(iso)) {
        case Some(ms) => return DateTime.now().toUnixTimeStamp().toMilliseconds() - ms
        case None => return Int64.Max
    }
}

public func daysSince(iso: String): Float64 {
    let ms = millisSince(iso)
    if (ms == Int64.Max) {
        return Float64.Inf
    }
    return Float64(ms) / 86400000.0
}

/// "3 分钟前" / "2 天前"
public func timeAgo(iso: String, lang: String): String {
    let zh = !isEnglish(lang)
    let ms = millisSince(iso)
    if (ms == Int64.Max) {
        return "-"
    }
    if (ms < 0) {
        // 时间戳在未来。一天内当作时钟轻微偏差（毫秒级、时区换算都可能造成），
        // 说「刚刚」无害；超过一天就必须承认时间不可信 ——
        // 旧实现一律说「刚刚」，于是 2030 年的提交显示「刚刚」并会持续 3 年多。
        let lateDays = -ms / 86400000
        if (lateDays >= 1) {
            return if (zh) { "⚠ 时间异常（晚于当前 ${lateDays} 天）" } else { "⚠ clock skew: ${lateDays}d in the future" }
        }
        return if (zh) { "刚刚" } else { "just now" }
    }
    let sec = ms / 1000
    if (sec < 60) {
        return if (zh) { "刚刚" } else { "just now" }
    }
    let min = sec / 60
    if (min < 60) {
        return if (zh) { "${min} 分钟前" } else { "${min}m ago" }
    }
    let hours = min / 60
    if (hours < 24) {
        return if (zh) { "${hours} 小时前" } else { "${hours}h ago" }
    }
    let days = hours / 24
    if (days < 30) {
        return if (zh) { "${days} 天前" } else { "${days}d ago" }
    }
    let months = days / 30
    if (months < 12) {
        return if (zh) { "${months} 个月前" } else { "${months}mo ago" }
    }
    return if (zh) { "${months / 12} 年前" } else { "${months / 12}y ago" }
}

/// 当前本地时间戳（毫秒）
public func nowMillis(): Int64 {
    return DateTime.now().toUnixTimeStamp().toMilliseconds()
}

/// 生成文件名安全的本地时间戳：2026-09-30T11-22-33
public func fileTimestamp(): String {
    let dt = DateTime.now()
    return "${pad4(dt.year)}-${pad2(monthToInt(dt.month))}-${pad2(dt.dayOfMonth)}T${pad2(dt.hour)}-${pad2(dt.minute)}-${pad2(dt.second)}"
}

func monthToInt(m: Month): Int64 {
    match (m) {
        case Month.January => return 1
        case Month.February => return 2
        case Month.March => return 3
        case Month.April => return 4
        case Month.May => return 5
        case Month.June => return 6
        case Month.July => return 7
        case Month.August => return 8
        case Month.September => return 9
        case Month.October => return 10
        case Month.November => return 11
        case Month.December => return 12
    }
}

public func pad2(v: Int64): String {
    if (v < 10) {
        return "0${v}"
    }
    return "${v}"
}

public func pad4(v: Int64): String {
    if (v < 10) {
        return "000${v}"
    } else if (v < 100) {
        return "00${v}"
    } else if (v < 1000) {
        return "0${v}"
    }
    return "${v}"
}

// ------------------------------ 日历日序号 ------------------------------
//
// YYYY-MM-DD ↔ 自 1970-01-01 起的天数。原先只有单向的 epochDays，住在 kernel/milestones.cj；
// 判据要写「相对今天的日期」得有逆向（不变量 167），而 util 是叶子——所以整组搬到这里，
// kernel 侧调用点与语义不变。

/// 简化历法换算：YYYY-MM-DD → 自 1970-01-01 的天数
public func epochDays(dateStr: String): Int64 {
    let y = Int64.parse(dateStr[0..4])
    var m = Int64.parse(dateStr[5..7])
    var d = Int64.parse(dateStr[8..10])
    // 防御性 clamp：脏数据不砖死整个 list/dashboard。
    // ⚠️ 现在它只是**兜底**了 —— 真正的闸门是 isIsoDate 的真实月长校验（#180）。
    // 留着是因为 milestones.cj 记着的那次事故：脏日期曾经让**所有项目**的仪表盘整体崩掉。
    if (m < 1) { m = 1 }
    if (m > 12) { m = 12 }
    if (d < 1) { d = 1 }
    if (d > 31) { d = 31 }
    return daysFromCivil(y, m, d)
}

/// 公历日期 → 自 1970-01-01 的天数（Hinnant 的 days_from_civil），`epochDaysToDate` 的逆。
///
/// 搬家时撞见的缺陷（显式改，不变量 167）：原公式
/// `(y-1970)*365 + (y-1969)/4 - (y-1901)/100 + (y-1601)/400 + …` 在 y < 1970 时三个分子是负数，
/// 而仓颉整数除法**向零截断**不是向下取整 ⇒ 1853–1968 年的日期差一天（往返判据逐日扫出来的；
/// 引擎实际用到的日期全在 1970 之后，所以从没发作）。1970 起逐日不变，由
/// `testEpochDaysMatchesLegacyFormulaSince1970` 钉住。
func daysFromCivil(y0: Int64, m: Int64, d: Int64): Int64 {
    var y = y0
    if (m <= 2) {
        y -= 1
    }
    let era = (if (y >= 0) { y } else { y - 399 }) / 400
    let yoe = y - era * 400                                                  // [0, 399]
    let mp = m + (if (m > 2) { -3 } else { 9 })                              // [0, 11]
    let doy = (153 * mp + 2) / 5 + d - 1                                     // [0, 365]
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy                          // [0, 146096]
    return era * 146097 + doe - 719468
}

public func isLeapYear(y: Int64): Bool {
    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

/// `epochDays` 的逆：自 1970-01-01 起的天数 → YYYY-MM-DD。
/// Howard Hinnant 的 civil_from_days（days_from_civil 的逆）：纯整数，没有月份查表与分支树。
/// 仓颉整数除法向零截断，所以 1970 年前的日期（z < 0）要先平移再除才是向下取整。
/// 往返判据 `testEpochDaysRoundTripsOverTwoCenturies` 钉住两个方向恒等（含闰年与世纪边界）。
public func epochDaysToDate(days: Int64): String {
    let z = days + 719468
    let era = (if (z >= 0) { z } else { z - 146096 }) / 146097
    let doe = z - era * 146097                                   // [0, 146096]
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365   // [0, 399]
    var y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)             // [0, 365]
    let mp = (5 * doy + 2) / 153                                 // [0, 11]
    let d = doy - (153 * mp + 2) / 5 + 1                         // [1, 31]
    let m = mp + (if (mp < 10) { 3 } else { -9 })                 // [1, 12]
    if (m <= 2) {
        y += 1
    }
    return "${pad4(y)}-${pad2(m)}-${pad2(d)}"
}

/// 相对今天的日期（本地日历日）：n 为正是未来，负是过去。
///
/// **判据里凡断言「未来 / 未逾期 / 还剩 N 天」，日期一律走它，不许写字面量**（不变量 167）：
/// 写死的「未来日期」到期即红。2027-01-01 实爆两条——`testMilestoneOverdue` /
/// `testMilestoneProgressWithoutRepo` 把「未来」写成了 `"2027-01-01"`，到期当天 daysToTarget == 0，
/// `> 0` 断言红；产品行为没错（到期当天不算逾期），是判据自己带着日历在跑。
public func dateFromToday(n: Int64): String {
    return epochDaysToDate(epochDays(nowIso()[..10]) + n)
}

// ------------------------------ 测试 ------------------------------

@Test
func testTimeAgoBasic(): Unit {
    let now = nowIso()
    @Assert(timeAgo(now, "zh") == "刚刚")
    @Assert(timeAgo(now, "en") == "just now")
}

@Test
func testFormatDateTime(): Unit {
    @Assert(formatDateTime("2026-09-30T10:00:00+08:00") == "2026-09-30 10:00")
    @Assert(formatDateTime("bogus") == "-")
    @Assert(formatDateOnly("2026-09-30T10:00:00+08:00") == "2026-09-30")
}

@Test
func testDaysSince(): Unit {
    let d = daysSince(nowIso())
    @Assert(d > -0.5 && d < 0.5)
    @Assert(daysSince("bad") == Float64.Inf)
}

@Test
func testFileTimestampShape(): Unit {
    let ts = fileTimestamp()
    @Assert(ts.size == 19)
    @Assert(ts.contains("T"))
}

@Test
func testPadHelpers(): Unit {
    @Assert(pad2(3) == "03")
    @Assert(pad2(13) == "13")
    @Assert(pad4(7) == "0007")
    @Assert(pad4(2026) == "2026")
}

@Test
func testParseIsoMillis(): Unit {
    @Assert(parseIsoMillis("2026-09-30T10:00:00+08:00").isSome())
    @Assert(parseIsoMillis("not-a-date").isNone())
}

@Test
func testFormatDateTimeReadable(): Unit {
    let f = formatDateTime("2026-09-30T13:05:00Z")
    @Assert(!f.isEmpty())
    @Assert(!f.contains("T"))
}

@Test
func testFormatDateTimeDoesNotSplitUtf8Char(): Unit {
    // 旧实现只查长度和第 4/7 位是不是 "-"，然后无条件切 [..10] 和 [11..16]。
    // 串里只要有一个多字节字符插在切点之前，切点就劈进字符中间，
    // 仓颉抛 "Invalid utf8 byte sequence" —— 整个命令崩掉。
    // 实测 journal.jsonl 里 at="2026-10-01T03:4中"（第 15 字节起是汉字），
    // `cambium journal` 报「内部错误：Invalid utf8 byte sequence」exit 1。
    // journal.jsonl 是面向用户的可读文件，还被 post-commit 钩子持续追加。
    @Assert(formatDateTime("2026-10-01T03:4中") == "-")
    // formatDateOnly 只切 [..10]，这个串的前 10 字节本来就是纯 ASCII，切片合法 ——
    // 它不受影响才是对的（否则就是防护过头误伤了正常输出）
    @Assert(formatDateOnly("2026-10-01T03:4中") == "2026-10-01")
    // 多字节前缀后索引 10 仍落在 ASCII 上，切片合法，不该被误伤成 "-"
    @Assert(formatDateOnly("中2026-10-01T03:45:00+08:00") == "中2026-10")
    // 第 5 位就不是 "-" 的
    @Assert(formatDateTime("2026-1中-01T00:00:00+08:00") == "-")
    // 多字节字符在切点之前（占住 [..10] 区间）
    @Assert(formatDateTime("中2026-10-01T03:45:00+08:00") == "-")

    // 正常串必须照常格式化，不能被这个防护误伤
    @Assert(formatDateTime("2026-10-01T03:45:00+08:00") == "2026-10-01 03:45")
    @Assert(formatDateOnly("2026-10-01T03:45:00+08:00") == "2026-10-01")
    @Assert(formatDateTime("短") == "-")
    @Assert(formatDateTime("") == "-")
}

@Test
func testIsUtf8Boundary(): Unit {
    // 判据是「该字节是不是某个字符的起始字节」，即不是 10xxxxxx 续字节。
    // 纯 ASCII 每个位置都是边界。
    @Assert(isUtf8Boundary("abc", 0))
    @Assert(isUtf8Boundary("abc", 1))
    @Assert(isUtf8Boundary("abc", 2))
    @Assert(isUtf8Boundary("abc", 3))
    // "中" = E4 B8 AD：0 是起始，1/2 是续字节
    @Assert(isUtf8Boundary("中", 0))
    @Assert(!isUtf8Boundary("中", 1))
    @Assert(!isUtf8Boundary("中", 2))
    // "a中b" = 61 E4 B8 AD 62：边界在 0/1/4
    @Assert(isUtf8Boundary("a中b", 0))
    @Assert(isUtf8Boundary("a中b", 1))
    @Assert(!isUtf8Boundary("a中b", 2))
    @Assert(!isUtf8Boundary("a中b", 3))
    @Assert(isUtf8Boundary("a中b", 4))
}

@Test
func testEpochDaysToDateKnownAnchors(): Unit {
    @Assert(epochDaysToDate(0) == "1970-01-01")
    @Assert(epochDaysToDate(19723) == "2024-01-01")        // testEpochDaysMonthBoundaries 的锚点
    @Assert(epochDaysToDate(epochDays("2000-03-01") - 2) == "2000-02-28")
    @Assert(epochDaysToDate(epochDays("2024-02-29")) == "2024-02-29")
    @Assert(epochDaysToDate(-1) == "1969-12-31")           // 1970 年前：向下取整那条分支
    @Assert(epochDaysToDate(epochDays("1900-03-01") - 1) == "1900-02-28")   // 世纪平年
}

/// 原公式（搬到 util 之前 kernel/milestones.cj 里的那一版）：只为证明 1970 起逐日不变。
func epochDaysLegacy(y: Int64, m0: Int64, d0: Int64): Int64 {
    var m = m0
    var d = d0
    if (m < 1) { m = 1 }
    if (m > 12) { m = 12 }
    if (d < 1) { d = 1 }
    if (d > 31) { d = 31 }
    let cum = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
    var days = (y - 1970) * 365 + (y - 1969) / 4 - (y - 1901) / 100 + (y - 1601) / 400
    days += cum[m - 1]
    if (m > 2 && isLeapYear(y)) {
        days += 1
    }
    return days + d - 1
}

@Test
func testEpochDaysMatchesLegacyFormulaSince1970(): Unit {
    // 引擎实际用到的全部区间（1970 起到 2200）：新旧公式逐日相等——换公式不是为了改行为
    let lo = epochDays("1970-01-01")
    let hi = epochDays("2200-12-31")
    for (d in lo..(hi + 1)) {
        let s = epochDaysToDate(d)
        let y = Int64.parse(s[0..4])
        let m = Int64.parse(s[5..7])
        let dd = Int64.parse(s[8..10])
        @Assert(epochDays(s) == epochDaysLegacy(y, m, dd))
    }
    // 而 1970 年前原公式确实差一天（举一例钉住「为什么要换」，别让后来者以为是多余改动）
    @Assert(epochDaysLegacy(1968, 12, 1) == epochDays("1968-12-01") + 1)
}

@Test
func testEpochDaysRoundTripsOverTwoCenturies(): Unit {
    // 1900-01-01 .. 2100-12-31 逐日往返：两个方向恒等，闰年与世纪边界都在里面
    let lo = epochDays("1900-01-01")
    let hi = epochDays("2100-12-31")
    // 1900-01-01 到 2100-12-31（含首尾）：201 年 × 365 + 49 个闰日（1904…2096，含 2000）− 1
    @Assert(hi - lo == 201 * 365 + 48)
    for (d in lo..(hi + 1)) {
        let s = epochDaysToDate(d)
        @Assert(s.size == 10)
        @Assert(epochDays(s) == d)
    }
}

@Test
func testDateFromTodayOffsets(): Unit {
    let today = nowIso()[..10]
    @Assert(epochDays(dateFromToday(0)) == epochDays(today))
    @Assert(epochDays(dateFromToday(30)) - epochDays(today) == 30)
    @Assert(epochDays(today) - epochDays(dateFromToday(-30)) == 30)
    // 跨月跨年也成立（+30 / -30 必然跨月；年末时跨年）
    @Assert(dateFromToday(30).size == 10)
    @Assert(dateFromToday(400) > today)       // 字典序 = 时间序（定宽 YYYY-MM-DD）
    @Assert(dateFromToday(-400) < today)
}

/// 不变量 167 的源码守卫：**断言「未来 / 未逾期 / 时间异常」的用例体里不许出现日期字面量**。
///
/// 2027-01-01 实爆：两条里程碑用例把「未来」写死成 `"2027-01-01"`，到期当天 daysToTarget == 0，
/// `> 0` 断言红——产品行为没错，是判据自己带着日历在跑。同类还有写死 `"2030-01-01"` 的两条，
/// 排在 2030-01-01 起爆。这种缺陷「当下观察不到」，只能用源码守卫钉（不变量 134）。
/// 判「未来」的断言形状：`daysToTarget > 0`、`!x.overdue`、`"时间异常"`、`"clock skew"`。
/// 命中任一形状的用例体里出现**不早于今天**的 `"20xx-xx-xx"` 字面量即红。
/// 为什么只盯「不早于今天」：炸弹的引信就是字面量日期本身——它一到「今天」断言就翻；
/// 已经过去的字面量（`"2000-01-01"` 当「过去」用）不会再翻，故意写坏的日期（`"2026-02-31"`）
/// 不是日历上的一天，也不算。
@Test
func testFutureAssertionsDoNotHardcodeCalendarDates(): Unit {
    let files = ArrayList<String>()
    cjSourceFiles("src", files)
    @Assert(files.size > 20)   // 前提：遍历器真的走进了源码
    var bodies = 0
    var offenders = ArrayList<String>()
    for (f in files) {
        match (readFileTextChecked(f)) {
            case Some(raw) =>
                // 注释剥掉（stripCjCommentEx）、字符串里的花括号抹平（flattenBracesInStrings）：
                // JSON 夹具里的 `{` 会让花括号配平提前收尾，用例体就被截错了
                let sb = StringBuilder()
                var st = CjStripState.Normal
                var inTri = false
                for (line in raw.split("\n")) {
                    let (stripped, next) = stripCjCommentEx(line, st)
                    st = next
                    let (flat, tri) = flattenBracesInStrings(stripped, inTri)
                    inTri = tri
                    sb.append(flat)
                    sb.append("\n")
                }
                let code = sb.toString()
                var from = 0
                while (true) {
                    let at = indexOfStrFrom(code, "func test", from)
                    if (at < 0) {
                        break
                    }
                    let paren = indexOfStrFrom(code, "(", at)
                    if (paren < 0) {
                        break
                    }
                    let needle = code[at..paren]
                    var advanced = false
                    match (extractBracedBody(code, needle)) {
                        case Some(body) =>
                            bodies += 1
                            if (assertsFuture(body) && hasFutureCalendarLiteral(body)) {
                                offenders.add(f + ": " + needle)
                                println("[lint] 断言未来的用例体里有日期字面量 → 改用 dateFromToday(n)：" + f + " " + needle)
                            }
                            from = at + body.size
                            advanced = true
                        case None => ()
                    }
                    if (!advanced) {
                        from = paren
                    }
                }
            case None => @Assert(false)
        }
    }
    // 前提：用例体真的被逐个抽出来了（814 条量级），别让「一个都没扫到」冒充通过
    @Assert(bodies > 500)
    @Assert(offenders.isEmpty())
}

/// 把一行源码里**字符串字面量内**的 `{` `}` 换成空格，代码里的原样保留；多行三引号串跨行跟踪。
/// 入参应当已经过 stripCjCommentEx（注释已剥）。字节级处理，多字节字符原样拷贝——
/// 不能用 `Rune(byte).toString()` 拼回去（那是把字节当码点，一个汉字会变成三个字符）。
func flattenBracesInStrings(line: String, inTriple: Bool): (String, Bool) {
    let bs = line.toArray()
    let out = ArrayList<UInt8>(bs.size)
    var tri = inTriple
    var inStr = false
    var i = 0
    while (i < bs.size) {
        let c = bs[i]
        let inLiteral = tri || inStr
        if (c == 0x5cu8 && inStr && i + 1 < bs.size) {
            out.add(c)
            out.add(bs[i + 1])
            i += 2
            continue
        }
        if (c == 0x22u8 && i + 2 < bs.size && bs[i + 1] == 0x22u8 && bs[i + 2] == 0x22u8) {
            // 三引号：开或闭都整体跳过（闭合之后同行的代码恢复常态）
            out.add(c)
            out.add(bs[i + 1])
            out.add(bs[i + 2])
            tri = !tri
            i += 3
            continue
        }
        if (c == 0x22u8 && !tri) {
            inStr = !inStr
            out.add(c)
            i += 1
            continue
        }
        if (inLiteral && (c == 0x7bu8 || c == 0x7du8)) {
            out.add(0x20u8)
        } else {
            out.add(c)
        }
        i += 1
    }
    return (String.fromUtf8(out.toArray()), tri)
}

/// 用例体里有没有「不早于今天」的日历日期字面量（形如 `"20xx-xx-xx`，且真是日历上的一天）。
func hasFutureCalendarLiteral(body: String): Bool {
    let bs = body.toArray()
    let today = dateFromToday(0)     // 定宽 YYYY-MM-DD：字典序 = 时间序
    let dq = 0x22u8
    var i = 0
    while (i + 11 <= bs.size) {
        // 引号 + `20` 起头，再跟 10 个 ASCII 数字 / 连字符
        if (bs[i] == dq && bs[i + 1] == 0x32u8 && bs[i + 2] == 0x30u8) {
            var shaped = true
            for (k in 0..10) {
                let b = bs[i + 1 + k]
                let digit = b >= 0x30u8 && b <= 0x39u8
                let dash = b == 0x2du8
                if (k == 4 || k == 7) {
                    if (!dash) { shaped = false }
                } else if (!digit) {
                    shaped = false
                }
            }
            if (shaped) {
                let lit = String.fromUtf8(bs[i + 1..i + 11])
                // 真是日历上的一天（往返恒等），且不早于今天
                if (epochDaysToDate(epochDays(lit)) == lit && lit >= today) {
                    return true
                }
            }
        }
        i += 1
    }
    return false
}

/// 用例体里有没有「断言未来」的形状。
func assertsFuture(body: String): Bool {
    if (body.contains("daysToTarget > 0") || body.contains("时间异常") || body.contains("clock skew")) {
        return true
    }
    // `!x.overdue`：往前回看标识符 / 点 / 空白，第一个有效字符是 `!`
    let bs = body.toArray()
    var i = indexOfStrFrom(body, "overdue", 0)
    while (i >= 0) {
        var j = i - 1
        while (j >= 0) {
            let b = bs[j]
            let ident = (b >= 0x30u8 && b <= 0x39u8) || (b >= 0x41u8 && b <= 0x5au8) ||
                (b >= 0x61u8 && b <= 0x7au8) || b == 0x5fu8 || b == 0x2eu8 || b == 0x20u8
            if (!ident) {
                break
            }
            j -= 1
        }
        if (j >= 0 && bs[j] == 0x21u8) {
            return true
        }
        i = indexOfStrFrom(body, "overdue", i + 7)
    }
    return false
}
