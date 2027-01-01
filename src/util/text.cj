// 文本处理工具：宽度计算、截断、Markdown 规整、JSON 提取。
package cambium.util

import std.collection.*
import std.time.*
import std.unittest.*
import std.unittest.testmacro.*

/// 显示宽度（CJK 宽字符按 2 计）
public func displayWidth(s: String): Int64 {
    var w: Int64 = 0
    for (r in s.runes()) {
        let cp = UInt32(r)
        if (isWide(cp)) {
            w += 2
        } else {
            w += 1
        }
    }
    return w
}

func isWide(cp: UInt32): Bool {
    return (cp >= 0x1100u32 && cp <= 0x115fu32)
        || (cp >= 0x2e80u32 && cp <= 0xa4cfu32)
        || (cp >= 0xac00u32 && cp <= 0xd7a3u32)
        || (cp >= 0xf900u32 && cp <= 0xfaffu32)
        || (cp >= 0xfe30u32 && cp <= 0xfe6fu32)
        || (cp >= 0xff00u32 && cp <= 0xff60u32)
        || (cp >= 0xffe0u32 && cp <= 0xffe6u32)
}

/// 按显示宽度截断（不是按字符数）
public func truncate(s: String, maxWidth: Int64, ellipsis: String): String {
    if (displayWidth(s) <= maxWidth) {
        return s
    }
    let ellWidth = displayWidth(ellipsis)
    let budget = maxWidth - ellWidth
    if (budget <= 0) {
        return ellipsis
    }
    var w: Int64 = 0
    let sb = StringBuilder()
    for (r in s.runes()) {
        let cw = if (isWide(UInt32(r))) { 2 } else { 1 }
        if (w + cw > budget) {
            break
        }
        sb.append(r.toString())
        w += cw
    }
    return sb.toString() + ellipsis
}

/// 中和 Cambium 托管区标记。
///
/// 引擎会把 commit subject、AI 生成的摘要、文件名等**完全不可信的文本**
/// 原样写进用户 README/AGENTS 的托管区。实测可远程触发的后果：
/// 一次 `git commit -m 'fix: <!-- deepgit:begin progress --> x'` 就能让
/// README 里多出一个假的 begin 标记，此后每次 update/deep 都因
/// 「标记结构异常」被拒 —— **写入通道永久焊死，且无法自愈**
/// （内容每次都从 commit subject 重新生成，必须用户手工编辑 README）。
///
/// 这里插入 U+200B（零宽空格）打断 `<!--` 与 `deepgit:` 的邻接。
/// 选它而不是转义成 `&lt;!--` 是因为渲染出来肉眼无差别、不破坏可读性；
/// 选它而不是在解析侧补救，是因为解析侧的防线（栈式配对、重名检测、
/// 归属闸门）已经证明挡得住破坏 —— 问题不在防线，在输入侧。
/// 在输入侧根治，一处改动消掉整类问题。
public func neutralizeMarkers(s: String): String {
    if (!s.contains("<!-- deepgit:")) {
        return s
    }
    return s.replace("<!-- deepgit:", "<!--\u{200b}deepgit:")
}

/// 折叠空白为单空格
public func oneLine(s: String): String {
    let sb = StringBuilder()
    var pendingSpace = false
    for (r in s.runes()) {
        let c = r.toString()
        if (c == " " || c == "\t" || c == "\n" || c == "\r") {
            pendingSpace = true
        } else {
            if (pendingSpace && sb.size > 0) {
                sb.append(" ")
            }
            pendingSpace = false
            sb.append(c)
        }
    }
    // 用户文本的收敛点：所有经 oneLine 进渲染结果的不可信内容都在此被中和。
    // 逐个调用点加是漏点之王（实测 commit subject / summary / highlights /
    // 文件名都能塞进标记），所以收在这一处。
    return neutralizeMarkers(sb.toString())
}

/// 折叠空白 + 按显示宽度截断。所有「把用户文本写进渲染结果」的地方都该走它。
///
/// 旧代码在这一点上有两套标准：render.cj:114 的 headSubject 截断到 48，
/// 而「最初提交」段的 `oneLine(c.subject)` 完全不截断。
/// 实测一个 20000 字符的 commit message 会让 README 出现**单行 20035 字符**，
/// 把 Markdown 表格和代码块布局彻底撑坏，且每次 update 都复现。
/// 两套标准并存必然漏点，所以收进一个函数，让漏点无处可藏。
public func oneLineClamped(s: String, maxWidth: Int64): String {
    return truncate(oneLine(s), maxWidth, "…")
}

/// 规整 Markdown：统一换行、压缩多余空行、确保单个结尾换行
public func tidyMarkdown(s: String): String {
    let normalized = s.replace("\r\n", "\n")
    var lines = ArrayList<String>()
    var blankRun = 0
    for (line in normalized.split("\n")) {
        let trimmedRight = trimRightSpaces(line)
        if (trimmedRight.isEmpty()) {
            blankRun += 1
            if (blankRun <= 1) {
                lines.add("")
            }
        } else {
            blankRun = 0
            lines.add(trimmedRight)
        }
    }
    // 去掉尾部空行
    while (!lines.isEmpty() && lines[lines.size - 1].isEmpty()) {
        lines.remove(at: lines.size - 1)
    }
    let sb = StringBuilder()
    for (i in 0..lines.size) {
        if (i > 0) {
            sb.append("\n")
        }
        sb.append(lines[i])
    }
    sb.append("\n")
    return sb.toString()
}

func trimRightSpaces(s: String): String {
    var end = s.size
    while (end > 0) {
        let c = s[end - 1]
        if (c == 0x20u8 || c == 0x09u8) {
            end -= 1
        } else {
            break
        }
    }
    return s[..end]
}

public func bulletList(items: ArrayList<String>): String {
    let sb = StringBuilder()
    for (item in items) {
        let t = oneLine(item)
        if (t.isEmpty()) {
            continue
        }
        sb.append("- ")
        sb.append(t)
        sb.append("\n")
    }
    return sb.toString()
}

/// 从 LLM 输出中提取 JSON：剥离代码块围栏，取最外层对象
public func extractJsonBlock(text: String): Option<String> {
    var s = text.trimAscii()
    let fenceStart = s.indexOf("```")
    if (fenceStart.isSome()) {
        let start = fenceStart.getOrThrow()
        let afterFence = s[start + 3..]
        // 跳过语言标记行
        let nl = afterFence.indexOf("\n")
        let body = if (nl.isSome()) { afterFence[nl.getOrThrow() + 1..] } else { afterFence }
        let fenceEnd = body.indexOf("```")
        s = if (fenceEnd.isSome()) { body[..fenceEnd.getOrThrow()] } else { body }
    }
    let firstBrace = s.indexOf("{")
    if (firstBrace.isNone()) {
        return None
    }
    let lastBrace = s.lastIndexOf("}")
    if (lastBrace.isNone()) {
        return None
    }
    let a = firstBrace.getOrThrow()
    let b = lastBrace.getOrThrow()
    if (b <= a) {
        return None
    }
    return Some(s[a..b + 1])
}

/// 近似 token 数（中英混合的粗略护栏，非精确计数）
public func approxTokens(s: String): Int64 {
    var cjk: Int64 = 0
    var other: Int64 = 0
    for (r in s.runes()) {
        let cp = UInt32(r)
        if (cp >= 0x3040u32 && cp <= 0x30ffu32 || cp >= 0x3400u32 && cp <= 0x9fffu32 || cp >= 0xf900u32 && cp <= 0xfaffu32) {
            cjk += 1
        } else {
            other += 1
        }
    }
    return Int64(Float64(cjk) * 1.2 + Float64(other) / 3.5) + 1
}

/// 按字节长度安全截断字符串（不切断 UTF-8 多字节序列）
public func truncateChars(s: String, maxChars: Int64): String {
    if (s.size <= maxChars) {
        return s
    }
    return s[..charBoundaryAt(s, maxChars)]
}

/// 按字节上限安全截断（不切断 UTF-8 字符）。所有来自外部的字符串切片都应经此。
public func safeSlice(s: String, maxBytes: Int64): String {
    if (maxBytes <= 0) {
        return ""
    }
    if (s.size <= maxBytes) {
        return s
    }
    return s[..charBoundaryAt(s, maxBytes)]
}

/// 返回 >= from 的第一个 UTF-8 字符边界（供「取尾部子串」用）。
/// from 落在多字节续字节中间时前移到该字符的起点；from 越界返回串长。
/// 与 charBoundaryAt 是一对：一个回退、一个前进。
public func nextCharBoundary(s: String, from: Int64): Int64 {
    let bytes = s.toArray()
    var i: Int64 = if (from < 0) { 0 } else { from }
    while (i < bytes.size) {
        let b = bytes[i]
        if (b < 0x80u8 || b >= 0xc0u8) {
            return i
        }
        i += 1
    }
    return Int64(bytes.size)
}

/// 返回 <= 目标字节位置的安全字符边界（避免切断 UTF-8 多字节序列）
public func charBoundaryAt(s: String, target: Int64): Int64 {
    let bytes = s.toArray()
    var i: Int64 = 0
    var last = 0
    while (i < bytes.size && i <= target) {
        let b = bytes[i]
        var step: Int64 = 1
        if (b >= 0xf0u8) {
            step = 4
        } else if (b >= 0xe0u8) {
            step = 3
        } else if (b >= 0xc0u8) {
            step = 2
        }
        if (i + step > target) {
            break
        }
        i += step
        last = i
    }
    return last
}

/// 缩进多行文本
public func indentLines(s: String, prefix: String): String {
    let sb = StringBuilder()
    let parts = s.split("\n")
    for (i in 0..parts.size) {
        if (i > 0) {
            sb.append("\n")
        }
        if (!parts[i].isEmpty()) {
            sb.append(prefix)
        }
        sb.append(parts[i])
    }
    return sb.toString()
}

/// 用分隔符拼接字符串数组
public func joinStrings(items: Collection<String>, sep: String): String {
    let sb = StringBuilder()
    var first = true
    for (item in items) {
        if (!first) {
            sb.append(sep)
        }
        first = false
        sb.append(item)
    }
    return sb.toString()
}

// ------------------------------ 测试 ------------------------------

@Test
func testDisplayWidth(): Unit {
    @Assert(displayWidth("abc") == 3)
    @Assert(displayWidth("中文") == 4)
    @Assert(displayWidth("a中b") == 4)
}

@Test
func testTruncate(): Unit {
    @Assert(truncate("hello world", 8, "…") == "hello w…")
    @Assert(truncate("中文测试文本", 6, "…") == "中文…")
    @Assert(truncate("short", 10, "…") == "short")
}

@Test
func testOneLine(): Unit {
    @Assert(oneLine("a  b\n\tc") == "a b c")
    @Assert(oneLine("  leading") == "leading")
}

@Test
func testTidyMarkdown(): Unit {
    let messy = "a\r\n\n\n\nb  \n"
    @Assert(tidyMarkdown(messy) == "a\n\nb\n")
    @Assert(tidyMarkdown("").isEmpty() == false)
}

@Test
func testExtractJsonBlock(): Unit {
    let fenced = "```json\n{\"a\": 1}\n```"
    @Assert(extractJsonBlock(fenced).getOrThrow() == "{\"a\": 1}")
    let plain = "prefix {\"b\": 2} suffix"
    @Assert(extractJsonBlock(plain).getOrThrow() == "{\"b\": 2}")
    @Assert(extractJsonBlock("no json").isNone())
}

@Test
func testApproxTokens(): Unit {
    @Assert(approxTokens("") == 1)
    @Assert(approxTokens("hello world") > 1)
    @Assert(approxTokens("中文字符测试") > 4)
}

/// 宽松 UTF-8 解码：非法字节序列替换为 U+FFFD，绝不抛异常。
/// 外部命令输出与用户文件都不可保证是合法 UTF-8，读取路径必须用它。
///
/// 快速路径（ROADMAP I.17）：先试标准库的 `String.fromUtf8`。实测（仓颉 1.0.5）它是**严格**的——
/// overlong / 代理区 / 越界 / 截断 / 孤立续字节一律抛异常（`Invalid unicode scalar value` /
/// `Invalid utf8 byte sequence`），所以「没抛」⇔ 字节串是合法 UTF-8 ⇔ 逐码点路径会原样产出同一串，
/// 合法输入（payload、git 输出的绝大多数）一次成型：5MB 实测 7–31ms，逐码点路径 0.9–2.2s。
/// 每次 `render index` 至少解码两个这么大的文件（payload + 旧产物的复用判定），架构图那条路
/// arch.json 要解三遍——以前光解码就占了大头。
/// 抛了就回落到逐码点路径：非法输入的行为逐字节不变。`fromUtf8LossySlow` 为此保留成对照实现，
/// 差分判据 `testFromUtf8LossyMatchesPerRuneReference` 钉两边恒等——哪天工具链把 `fromUtf8`
/// 放宽了（比如收 overlong），差分判据会先红，而不是让「宽松路径洗白了非法序列」悄悄上线。
public func fromUtf8Lossy(bytes: Array<UInt8>): String {
    try {
        return String.fromUtf8(bytes)
    } catch (e: Exception) {
        return fromUtf8LossySlow(bytes)
    }
}

/// `fromUtf8Lossy` 的逐码点实现：快速路径抛异常时的回落，也是差分判据的对照。
/// 不再直接从读取路径调用（那些地方调 `fromUtf8Lossy`）。
func fromUtf8LossySlow(bytes: Array<UInt8>): String {
    let sb = StringBuilder()
    var i: Int64 = 0
    while (i < bytes.size) {
        let b0 = bytes[i]
        if (b0 < 0x80u8) {
            sb.append(Rune(UInt32(b0)).toString())
            i += 1
            continue
        }
        var need: Int64 = 0
        var cp: UInt32 = 0
        if (b0 >= 0xc2u8 && b0 <= 0xdfu8) {
            need = 2
            cp = UInt32(b0 & 0x1fu8)
        } else if (b0 >= 0xe0u8 && b0 <= 0xefu8) {
            need = 3
            cp = UInt32(b0 & 0x0fu8)
        } else if (b0 >= 0xf0u8 && b0 <= 0xf4u8) {
            need = 4
            cp = UInt32(b0 & 0x07u8)
        } else {
            sb.append("\u{fffd}")
            i += 1
            continue
        }
        if (i + need > bytes.size) {
            sb.append("\u{fffd}")
            i += 1
            continue
        }
        var ok = true
        var k: Int64 = 1
        while (k < need) {
            let c = bytes[i + k]
            if (c < 0x80u8 || c > 0xbfu8) {
                ok = false
                break
            }
            // overlong 最小性（与 json.cj 的 runeFromUtf8At 同一口径，审查 L13）：
            // E0 的首续字节必须 ≥ 0xA0、F0 的必须 ≥ 0x90——否则 `E0 80 80`
            // 这类序列会被「洗白」成真实码点而不是替换符。
            if (k == 1 && need == 3 && b0 == 0xe0u8 && c < 0xa0u8) {
                ok = false
                break
            }
            if (k == 1 && need == 4 && b0 == 0xf0u8 && c < 0x90u8) {
                ok = false
                break
            }
            cp = (cp << 6) | UInt32(c & 0x3fu8)
            k += 1
        }
        if (!ok) {
            sb.append("\u{fffd}")
            i += 1
            continue
        }
        // 校验码点范围（排除代理区与越界）
        if (cp > 0x10ffffu32 || (cp >= 0xd800u32 && cp <= 0xdfffu32)) {
            sb.append("\u{fffd}")
        } else {
            sb.append(Rune(cp).toString())
        }
        i += need
    }
    return sb.toString()
}

@Test
func testFromUtf8LossyRejectsOverlong(): Unit {
    // overlong 编码必须替换为 U+FFFD，与 json.cj 的 runeFromUtf8At 同口径
    // （审查 L13）：`E0 80 80` 曾被「洗白」成 U+0000——非法但可解码。
    @Assert(fromUtf8Lossy([0xe0u8, 0x80u8, 0x80u8]) == "\u{fffd}\u{fffd}\u{fffd}")
    @Assert(fromUtf8Lossy([0xf0u8, 0x80u8, 0x80u8, 0x80u8]) == "\u{fffd}\u{fffd}\u{fffd}\u{fffd}")
    // 0xC0/0xC1 前导（二字节 overlong）同样要替换
    @Assert(fromUtf8Lossy([0xc0u8, 0x80u8]) == "\u{fffd}\u{fffd}")
    // 合法序列不受影响
    @Assert(fromUtf8Lossy("中".toArray()) == "中")
    @Assert(fromUtf8Lossy([0xf0u8, 0x9fu8, 0x98u8, 0x80u8]) == "😀")
}

@Test
func testSafeSliceDoesNotSplitUtf8(): Unit {
    let s = "中文提交信息内容很长"  // 每字 3 字节
    @Assert(safeSlice(s, 4) == "中")        // 4 落在"中"之后、第二个字中间 → 退到边界
    @Assert(safeSlice(s, 3) == "中")
    @Assert(safeSlice(s, 2) == "")          // 不足一个字
    @Assert(safeSlice(s, 0) == "")
    @Assert(safeSlice(s, 1000) == s)
    // 结果必须是合法 UTF-8（能再次编码不抛）
    @Assert(safeSlice(s, 7).toArray().size <= 7)
}

@Test
func testTruncateCharsIsCharSafe(): Unit {
    let s = "中文字符测试内容"
    // 目标字节位置落在字符中间时，不得切断
    let t = truncateChars(s, 7)
    @Assert(displayWidth(t) % 2 == 0)
    @Assert(s.startsWith(t))
    @Assert(truncateChars("abc", 10) == "abc")
}

@Test
func testFromUtf8LossyValid(): Unit {
    @Assert(fromUtf8Lossy("你好abc".toArray()) == "你好abc")
    @Assert(fromUtf8Lossy(Array<UInt8>()).size == 0)
}

@Test
func testFromUtf8LossyInvalid(): Unit {
    // 单个非法字节
    let bad: Array<UInt8> = [0xffu8, 0x61u8]
    let s = fromUtf8Lossy(bad)
    @Assert(s.contains("a"))
    @Assert(s.contains("\u{fffd}"))
    // 截断的多字节序列
    let truncated: Array<UInt8> = [0xe4u8, 0xb8u8]
    @Assert(fromUtf8Lossy(truncated).contains("\u{fffd}"))
    // GBK 中文（常见于中文提交信息）
    let gbk: Array<UInt8> = [0xc4u8, 0xe3u8, 0xbau8, 0xc3u8]
    @Assert(fromUtf8Lossy(gbk).size > 0)
}

/// 快速路径与逐码点对照实现必须恒等——对**任意**字节串，不只是挑出来的样本。
/// 三组输入：边界码点（每个 UTF-8 长度两端）、每类非法序列（对照 json.cj L13 那张表）、
/// 定长伪随机字节串（三种字节分布各几百条，长度 0–64）。
/// 末尾两条计数断言防「空转」：样本里既要有走快速路径的、也要有走逐码点路径的，
/// 否则任何一边没被比到也全绿。
@Test
func testFromUtf8LossyMatchesPerRuneReference(): Unit {
    let cases = ArrayList<Array<UInt8>>()
    // ① 边界码点：1 / 2 / 3 / 4 字节各自的上下界、代理区两侧、码点空间两端
    let cps: Array<UInt32> = [
        0x0u32, 0x1u32, 0x7fu32, 0x80u32, 0xffu32, 0x100u32, 0x7ffu32,
        0x800u32, 0xd7ffu32, 0xe000u32, 0xffffu32, 0x10000u32, 0x10001u32,
        0x10fffeu32, 0x10ffffu32, 0x4e2du32, 0x1f600u32
    ]
    for (cp in cps) {
        cases.add(Rune(cp).toString().toArray())
    }
    // 把边界码点连成一串：解码器在长度切换处最容易错位
    let joined = StringBuilder()
    for (cp in cps) {
        joined.append(Rune(cp).toString())
    }
    cases.add(joined.toString().toArray())
    // ② 每类非法序列，各带一个「夹在合法字符中间」的变体（错位恢复要看它）
    let invalid: Array<Array<UInt8>> = [
        [0x80u8], [0xbfu8], [0xc0u8, 0x80u8], [0xc1u8, 0xbfu8],
        [0xe0u8, 0x80u8, 0x80u8], [0xe0u8, 0x9fu8, 0xbfu8],
        [0xf0u8, 0x80u8, 0x80u8, 0x80u8], [0xf0u8, 0x8fu8, 0xbfu8, 0xbfu8],
        [0xedu8, 0xa0u8, 0x80u8], [0xedu8, 0xbfu8, 0xbfu8],
        [0xf4u8, 0x90u8, 0x80u8, 0x80u8], [0xf5u8, 0x80u8, 0x80u8, 0x80u8],
        [0xf8u8, 0x80u8, 0x80u8, 0x80u8], [0xffu8], [0xfeu8],
        [0xc3u8], [0xe4u8, 0xb8u8], [0xf0u8, 0x9fu8, 0x98u8],
        [0xe4u8, 0x41u8, 0xb8u8], [0xf0u8, 0x9fu8, 0x28u8, 0x80u8],
        [0xf0u8, 0x9fu8, 0x98u8, 0xc0u8], [0xc4u8, 0xe3u8, 0xbau8, 0xc3u8]
    ]
    for (b in invalid) {
        cases.add(b)
        let wrapped = ArrayList<UInt8>()
        wrapped.add(all: "a中".toArray())
        wrapped.add(all: b)
        wrapped.add(all: "z文".toArray())
        cases.add(wrapped.toArray())
    }
    // ③ 伪随机（LCG，模 2^31，不溢出）：全字节域 / ASCII 为主 / 高位为主
    let masks: Array<UInt8> = [0xffu8, 0x7fu8, 0xf0u8]
    for (mask in masks) {
        var seed: Int64 = 20260101
        for (_ in 0..400) {
            seed = (seed * 1103515245 + 12345) % 2147483648
            let n = (seed >> 7) % 65
            let buf = ArrayList<UInt8>(n)
            for (_ in 0..n) {
                seed = (seed * 1103515245 + 12345) % 2147483648
                var b = UInt8((seed >> 16) & 0xff)
                if (mask == 0x7fu8) {
                    b = b & 0x7fu8
                } else if (mask == 0xf0u8) {
                    // 高位为主：一半概率落进 C2–F4 前导区间，另一半全字节域
                    if ((seed & 1) == 0) { b = 0xc2u8 + (b % 0x33u8) }
                }
                buf.add(b)
            }
            cases.add(buf.toArray())
        }
    }
    var fastHits = 0
    var slowHits = 0
    for (b in cases) {
        let want = fromUtf8LossySlow(b)
        let got = fromUtf8Lossy(b)
        @Assert(got == want)
        let strict = try {
            String.fromUtf8(b)
            true
        } catch (e: Exception) {
            false
        }
        if (strict) {
            fastHits += 1
        } else {
            slowHits += 1
        }
    }
    @Assert(fastHits > 100)
    @Assert(slowHits > 100)
}

/// I.17 的目的是速度：差分判据只钉「结果不变」，钉不住「快速路径被摘掉」。
/// 比值判据对机器负载不敏感——两条路径同进程、同负载下计时，各取 3 次里的最小值；
/// 实测比值约 100 倍（5MB：7–31ms 对 0.9–2.2s），阈值只取 5 倍。
@Test
func testFromUtf8LossyFastPathIsFarFasterThanPerRuneDecoding(): Unit {
    let target = 2 * 1024 * 1024
    let unit = "{\"id\":\"f:src/graph/extract.cj:123:name\",\"qual\":\"canopy.ui.中文符号\",\"kind\":\"func\"}\n".toArray()
    let buf = ArrayList<UInt8>(target)
    while (buf.size + unit.size <= target) {
        buf.add(all: unit)
    }
    let payload = buf.toArray()
    var slowBest = Int64.Max
    var fastBest = Int64.Max
    for (_ in 0..3) {
        let s0 = MonoTime.now()
        let viaSlow = fromUtf8LossySlow(payload)
        let s1 = (MonoTime.now() - s0).toNanoseconds()
        if (s1 < slowBest) {
            slowBest = s1
        }
        let f0 = MonoTime.now()
        let viaFast = fromUtf8Lossy(payload)
        let f1 = (MonoTime.now() - f0).toNanoseconds()
        if (f1 < fastBest) {
            fastBest = f1
        }
        @Assert(viaFast == viaSlow)
    }
    @Assert(fastBest * 5 < slowBest)
}

// ------------------------------ String 扩展 ------------------------------
//
// 仓颉的 extend 允许给任何类型补方法（无需继承/包装），这里把散落各处的
// "trim + isEmpty" 与 "取首行" 收敛成语义化方法。

extend String {
    /// 空白行判断：空串或仅含空白字符
    public func isBlank(): Bool {
        return this.trimAscii().isEmpty()
    }

    /// 取第一行（无换行则原样返回）
    public func firstLine(): String {
        return match (this.indexOf("\n")) {
            case Some(i) => this[..i]
            case None => this
        }
    }

    /// 按字符安全截断并按需补省略号（UTF-8 边界安全）
    public func ellipsis(maxChars: Int64): String {
        if (this.size <= maxChars) {
            return this
        }
        return truncateChars(this, maxChars) + "…"
    }
}

// ------------------------------ 测试 ------------------------------

@Test
func testStringExtensions(): Unit {
    @Assert("".isBlank())
    @Assert("   \t\n".isBlank())
    @Assert(!"x".isBlank())
    @Assert("hello\nworld".firstLine() == "hello")
    @Assert("no-newline".firstLine() == "no-newline")
    @Assert("\n".firstLine() == "")
    // 中文不会被截断出乱码
    let e = "仓颉语言特性演示字符串".ellipsis(6)
    @Assert(e.size <= 6 + "…".size)
    @Assert(e.endsWith("…"))
    @Assert("短的".ellipsis(10) == "短的")
}

@Test
func testFirstLineOnLongText(): Unit {
    let text = "# 标题\n\n正文内容\n更多"
    @Assert(text.firstLine() == "# 标题")
}

/// Markdown 表格单元格转义。
///
/// 单元格里的 `|` 会把一行劈成额外的列，整张表从这一行起错位。
/// 命中点都是**用户可控**的文本，不是引擎生成的：
///   - 分支名：`git branch 'feat|injected|branch'` 是完全合法的 ref
///   - 提交标题：`git commit -m "fix: 标题|带|竖线"`
///   - 里程碑名：任意字符串
///
/// 实测报告里 `| feat|injected|branch | 已合并 | 0 | 刚刚 feat: 标题|带|竖线 |`
/// 这一行有 7 个单元格，而表头只有 4 列 —— 表格从这里开始全是乱的。
///
/// 这与「标记注入」「未截断超长文本」是同一族问题的**转义维度**：
/// neutralizeMarkers 只处理 `<!-- deepgit:` 标记，从不转义表格结构字符。
/// 换行同样要处理 —— 单元格里的换行会提前结束这一行。
public func mdCell(s: String): String {
    let sb = StringBuilder()
    // ⚠️ 必须按 rune 迭代，不能按字节。
    // 按字节走会把多字节 UTF-8 序列拆成独立字符，中文全部变乱码
    // （实测分支表里「1 分钟前 feat: 标题|带|竖线」变成「1 åéå³é¢å¿ ...」）。
    for (r in s.runes()) {
        let c = r.toString()
        if (c == "\n" || c == "\r") {
            sb.append(" ")
        } else if (c == "|") {
            sb.append("\\")
            sb.append("|")
        } else {
            sb.append(c)
        }
    }
    return sb.toString()
}

@Test
func testMdCellEscapesPipeAndNewline(): Unit {
    // 单元格里的 | 会把一行劈成额外的列，整张表从这行起错位。
    // 命中点都是用户可控文本：`git branch 'feat|injected|branch'` 是合法 ref，
    // `git commit -m "fix: 标题|带|竖线"` 同理，里程碑名更是任意字符串。
    // 实测报告里那一行有 7 个单元格而表头只有 4 列。
    @Assert(mdCell("feat|injected|branch") == "feat\\|injected\\|branch")
    @Assert(mdCell("标题|带|竖线") == "标题\\|带\\|竖线")
    // 换行会提前结束这一行
    @Assert(mdCell("a\nb") == "a b")
    @Assert(mdCell("a\r\nb") == "a  b")
    // 正常文本不受影响
    @Assert(mdCell("main") == "main")
    @Assert(mdCell("") == "")
    // ⚠️ 多字节字符必须原样保留。按字节迭代会把 UTF-8 序列拆成独立字符，
    // 中文全部变乱码（实测报告里「1 分钟前 feat: 标题」变成「1 åéå³é¢å¿ ...」）。
    @Assert(mdCell("中文测试") == "中文测试")
    @Assert(mdCell("feat|中文") == "feat\\|中文")
    @Assert(mdCell("🎉|emoji") == "🎉\\|emoji")
    // 表头级联：转义后每行的未转义竖线数必须一致（4 列表格 = 5 个）
    @Assert(mdCell("a|b|c|d|e").split("|").size == 5)
}

/// 往前找最近的换行，返回它的下标 +1（即该行起点）。找不到就返回 0。
public func lastIndexBefore(s: String, idx: Int64): Int64 {
    // ⚠️ 仓颉里 `s[i]` 对 String 给的是 UInt8，不是字符 ——
    // 拿字符串字面量去比会编译失败（`==` 两边类型不同）。
    var i = idx - 1
    while (i >= 0) {
        if (s[i] == 0x0Au8) {   // '\n'
            return i + 1
        }
        i -= 1
    }
    return 0
}


/// 带起点偏移的子串搜索（纯字节扫描，不做切片，UTF-8 安全）；找不到 = -1。
/// 与 indexOfFrom 的区别：那个找不到返回 s.size（调用方自己判越界），这个要区分「没找到」。
/// 两份图谱产物（热力图 / 架构图）读模板版本标记、Dendro 的检测器都从某处之后接着找——放工具包，不分层。
public func indexOfStrFrom(s: String, target: String, from: Int64): Int64 {
    let sB = s.toArray(); let tB = target.toArray()
    if (tB.size == 0) { return -1 }
    let n = Int64(sB.size); let m = Int64(tB.size)
    var i = from
    if (i < 0) { i = 0 }
    while (i + m <= n) {
        var found = true
        for (j in 0..m) {
            if (sB[i + j] != tB[j]) { found = false; break }
        }
        if (found) { return i }
        i += 1
    }
    return -1
}

/// 从 idx 起往后找 needle，返回下标；找不到返回 s.size（调用方自己判越界）。
public func indexOfFrom(s: String, idx: Int64, needle: String): Int64 {
    match (s.indexOf(needle, idx)) {
        case Some(i) => return i
        case None => return s.size
    }
}

/// 引擎支持的语言（**唯一来源**）。
///
/// ⚠️ 缺陷 #203：这里原来没有清单，只有一句散落全仓的 `lang != "en"`。
/// 实测 20 份副本，跨 7 个文件（render 10 / cli 3 / progress 2 / narrative 2 /
/// report 1 / store 1 / time 1），语义完全相同。
/// 危害有两层：
///   ① `config set language fr` 报「✓ 已设置」，而引擎只有 `en` / 中文两条路，
///      于是**任何非 "en" 的值都渲染成中文** —— 写入口接受了一个引擎不会兑现的值，
///      与 #202（设了但被丢弃）同族。
///   ② 将来要加第三种语言，得改 20 处。**漏一处就出半中半英的输出**，
///      那比单一语言更糟 —— 用户看到的是一份自相矛盾的文件。
public let SUPPORTED_LANGUAGES = ["zh", "en"]

/// 是不是英文输出。**20 处判定的唯一口径。**
public func isEnglish(lang: String): Bool {
    return lang == "en"
}

/// 进程级界面语言提示。**util 是叶子层**（不得 import kernel/cli），
/// 而它自己的错误/告警文案同样是用户可见的（M20：exec.cj 的子进程超时告警、
/// errors.cj 的内部错误、paths.cj 的删除失败告警原先全是硬编码中文，
/// en 用户在错误路径上看到的仍是中文）。由启动处在 loadConfig() 之后
/// `setUiLanguage()` 一次；未设置时是引擎默认语言（中文）。
///
/// ⚠️ 这是**只写一次的启动参数**，不是运行时可切换项：进程内多处读、无锁。
/// 若将来要支持运行中切语言，先回答「已渲染过的文本怎么办」。
private var uiLang: String = "zh"

/// 设置进程界面语言（启动处调用一次）。
public func setUiLanguage(lang: String): Unit {
    uiLang = lang
}

/// 当前界面语言（诊断用）。
public func uiLanguage(): String {
    return uiLang
}

/// 双语话术选择器：`pickText("Unknown command: X", "未知命令：X")`。
/// 英文在前 —— 与默认语言（中文）对照着读，「英文是翻译」更贴近事实。
/// cli 的 T() 是它的转发，全仓只有这一处读 uiLang。
public func pickText(en: String, zh: String): String {
    return if (isEnglish(uiLang)) { en } else { zh }
}

/// 语言取值的判据（写入口 / 读路径共用，同 #202 的三层纪律）。
/// 返回空串表示合法，否则返回该报给用户的原因。
public func languageError(v: String): String {
    for (s in SUPPORTED_LANGUAGES) {
        if (s == v) {
            return ""
        }
    }
    return pickText(
        "language only supports: ${joinStrings(SUPPORTED_LANGUAGES, ", ")} (got \"${v}\")",
        "language 只支持：${joinStrings(SUPPORTED_LANGUAGES, ", ")}（收到 \"${v}\"）")
}
