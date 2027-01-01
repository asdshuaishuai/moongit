// web.cj — 引擎自带的本地网页控制台（`cambium web`）：HTTP/1.1 服务（仅回环）+ JSON API。
//
// 【为什么是它】2027-01-02 用户-directed：「给引擎制作一个网页版的交互界面，只给引擎用的」。
// 引擎历史上删过给客户端用的 HTTP 服务端（2026-10-02，不变量 58：传输面收敛到 CLI --json + MCP）。
// 这次加回来的是**只给人用的引擎控制台**，不是客户端接口：
//   · 只绑 127.0.0.1（回环）：Host 必须是回环名、无 CORS、POST 校验 Origin / Sec-Fetch-Site / Content-Type；
//   · 页面（/、/app.css、/app.js）内嵌在二进制里，单页应用同源 fetch 下面的 /api/*；
//   · 客户端（Canopy）契约不变：仍只经 CLI 子进程与 MCP(stdio)，不得依赖本服务；
//   · 网络 API（Socket / bind / listen）全仓**只允许出现在本文件**——util/paths.cj 的源 lint 钉住；
//     其它文件仍然零 socket，FFI 红线不变（仅 util/sqlite.cj 豁免）。
//
// 【串行处理】本地单用户；每次请求是一个毫秒级读，或一个明确的写动作（update / deep / render）。
// 串行让并发写（registry / journal / milestones 的文件锁）不出现在同一进程的多线程里，行为与 CLI 一致。
// 代价：一个长请求（deep / render index）期间其它标签页的请求排队——本地控制台接受这个代价。
package cambium.cli

import std.collection.*
import std.convert.*
import std.env.*
import std.net.*
import std.time.*
import cambium.flow.*
import cambium.graph.*
import cambium.kernel.*
import cambium.util.*
import cambium.dendro.*

/// 默认端口（与 config.cj 里那份已废弃的 `server` 遗留样本一致，不新增配置项）。
public let WEB_DEFAULT_PORT: Int64 = 7777
/// 请求体上限（防 Content-Length OOM）：所有 API 都是小 JSON。
public let WEB_MAX_BODY: Int64 = 1048576
/// 请求头上限（防无界读取）。
public let WEB_MAX_HEADER: Int64 = 65536
/// 控制台唯一监听的地址——回环，绝不对外。
public let WEB_BIND_HOST: String = "127.0.0.1"

let WEB_GIT_OPS: Array<String> = ["status", "pull", "push", "commit", "stash", "unstash", "fetch"]

// ------------------------------ 数据形状 ------------------------------

class WebHead {
    let method: String
    let path: String
    let query: String
    let headers: HashMap<String, String>

    init(method: String, path: String, query: String, headers: HashMap<String, String>) {
        this.method = method
        this.path = path
        this.query = query
        this.headers = headers
    }
}

class WebRequest {
    let method: String
    let path: String
    let query: String
    let headers: HashMap<String, String>
    let body: String

    init(method: String, path: String, query: String, headers: HashMap<String, String>, body: String) {
        this.method = method
        this.path = path
        this.query = query
        this.headers = headers
        this.body = body
    }
}

class WebResponse {
    let status: Int64
    let contentType: String
    let body: String
    /// 额外响应头行（每行以 \r\n 结尾）；空串 = 没有。
    let headers: String

    init(status: Int64, contentType: String, body: String, headers: String) {
        this.status = status
        this.contentType = contentType
        this.body = body
        this.headers = headers
    }
}

// ------------------------------ 地址与安全判定（纯函数，可单测） ------------------------------

/// 监听地址：回环 + 端口。抽成函数是为了让「绑的到底是不是回环」有单测和源 lint 两重守卫。
func webBindAddress(port: Int64): IPSocketAddress {
    return IPSocketAddress(WEB_BIND_HOST, UInt16(port))
}

/// Host 头必须是回环名（挡 DNS rebinding）。缺失 Host 的原始客户端放行（浏览器必带 Host）。
func webHostAllowed(hostFull: String): Bool {
    let h = hostFull.trimAscii().toAsciiLower()
    if (h.isEmpty()) {
        return true
    }
    var host = h
    if (host.startsWith("[")) {
        match (host.indexOf("]")) {
            case Some(close) => host = host[..close + 1]
            case None => ()
        }
    } else {
        match (host.indexOf(":")) {
            case Some(colon) => host = host[..colon]
            case None => ()
        }
    }
    return host == "127.0.0.1" || host == "localhost" || host == "[::1]" || host == "::1"
}

/// POST 的 Origin 校验：只接受同源（本机 127.0.0.1 / localhost + 本端口）。
/// 缺 Origin（curl 等本机工具）放行；有 Origin 就必带且必须同源——跨站网页的
/// 简单请求（text/plain）绕不过这道检查（浏览器发 POST 必带 Origin）。
func webOriginAllowed(origin: String, port: Int64): Bool {
    let o = origin.trimAscii().toAsciiLower()
    if (o.isEmpty()) {
        return true
    }
    let p = port.toString()
    if (o == "http://127.0.0.1:${p}" || o == "http://localhost:${p}") {
        return true
    }
    if (port == 80 && (o == "http://127.0.0.1" || o == "http://localhost")) {
        return true
    }
    return false
}

func webContentTypeJson(ct: String): Bool {
    let c = ct.trimAscii().toAsciiLower()
    return c == "application/json" || c.startsWith("application/json;")
}

/// 错误状态码映射：USAGE → 400、NOT_FOUND → 404、其余 500。
func webErrorStatus(code: String): Int64 {
    match (code) {
        case "USAGE" => return 400
        case "NOT_FOUND" => return 404
        case _ => return 500
    }
}

// ------------------------------ HTTP 解析（纯函数，可单测） ------------------------------

func webFindHeaderEnd(raw: ArrayList<UInt8>): Int64 {
    if (raw.size < 4) {
        return -1
    }
    var i: Int64 = 0
    while (i + 3 < raw.size) {
        if (raw[i] == 0x0du8 && raw[i + 1] == 0x0au8 && raw[i + 2] == 0x0du8 && raw[i + 3] == 0x0au8) {
            return i
        }
        i += 1
    }
    return -1
}

func webHeader(headers: HashMap<String, String>, name: String): String {
    match (headers.get(name)) {
        case Some(v) => return v
        case None => return ""
    }
}

func webParseHead(headerText: String): Option<WebHead> {
    let lines = headerText.split("\r\n")
    if (lines.size == 0) {
        return None
    }
    let parts = lines[0].split(" ")
    if (parts.size < 2) {
        return None
    }
    let method = parts[0]
    let fullPath = parts[1]
    if (method.isEmpty() || !fullPath.startsWith("/")) {
        return None
    }
    if (fullPath.contains("\u{0}")) {
        return None
    }
    var path = fullPath
    var query = ""
    match (fullPath.indexOf("?")) {
        case Some(i) =>
            path = fullPath[..i]
            query = fullPath[i + 1..]
        case None => ()
    }
    let headers = HashMap<String, String>()
    var i: Int64 = 1
    while (i < lines.size) {
        let line = lines[i]
        if (!line.isEmpty()) {
            match (line.indexOf(":")) {
                case Some(ci) =>
                    let k = line[..ci].trimAscii().toAsciiLower()
                    let v = line[ci + 1..].trimAscii()
                    if (!k.isEmpty()) {
                        headers[k] = v
                    }
                case None => ()
            }
        }
        i += 1
    }
    return Some(WebHead(method, path, query, headers))
}

/// Content-Length 严格解析：纯 ASCII 数字（不接受符号/空白夹杂/非数字）。
func webParseLength(text: String): Option<Int64> {
    let t = text.trimAscii()
    if (t.isEmpty() || t.size > 12) {
        return None
    }
    var i: Int64 = 0
    while (i < t.size) {
        let c = t[i]
        if (c < 0x30u8 || c > 0x39u8) {
            return None
        }
        i += 1
    }
    try {
        return Some(Int64.parse(t))
    } catch (e: Exception) {
        return None
    }
}

/// 从原始字节解析一条完整请求（头 + 按 Content-Length 声明的 body）。
/// 缺字节/格式不合法/超限一律 None —— 连接层据此回 400/413。
func webParseRequest(raw: ArrayList<UInt8>): Option<WebRequest> {
    let headerEnd = webFindHeaderEnd(raw)
    if (headerEnd < 0) {
        return None
    }
    let headText = fromUtf8Lossy(raw[..headerEnd].toArray())
    let head = match (webParseHead(headText)) {
        case Some(h) => h
        case None => return None
    }
    let clText = webHeader(head.headers, "content-length")
    var len: Int64 = 0
    if (!clText.isEmpty()) {
        match (webParseLength(clText)) {
            case Some(n) => len = n
            case None => return None
        }
    }
    if (len > WEB_MAX_BODY) {
        return None
    }
    let start = headerEnd + 4
    if (Int64(raw.size) < start + len) {
        return None
    }
    var body = ""
    if (len > 0) {
        body = fromUtf8Lossy(raw[start..start + len].toArray())
    }
    return Some(WebRequest(head.method, head.path, head.query, head.headers, body))
}

// ------------------------------ 查询串解码（纯函数） ------------------------------

func webHexVal(c: Byte): Option<Int64> {
    if (c >= 0x30u8 && c <= 0x39u8) {
        return Some(Int64(c - 0x30u8))
    }
    if (c >= 0x61u8 && c <= 0x66u8) {
        return Some(Int64(c - 0x61u8) + 10)
    }
    if (c >= 0x41u8 && c <= 0x46u8) {
        return Some(Int64(c - 0x41u8) + 10)
    }
    return None
}

/// 百分号解码 + `+` 当空格（查询串口径）；非法转义原样保留，非法 UTF-8 用替换符（不崩）。
func webUrlDecode(s: String): String {
    let bytes = s.toArray()
    let out = ArrayList<UInt8>()
    var i: Int64 = 0
    while (i < bytes.size) {
        let c = bytes[i]
        if (c == 0x25u8 && i + 2 < bytes.size) {
            let hi = webHexVal(bytes[i + 1])
            let lo = webHexVal(bytes[i + 2])
            match ((hi, lo)) {
                case (Some(h), Some(l)) =>
                    out.add(UInt8(h * 16 + l))
                    i += 3
                case _ =>
                    out.add(c)
                    i += 1
            }
        } else if (c == 0x2bu8) {
            out.add(0x20u8)
            i += 1
        } else {
            out.add(c)
            i += 1
        }
    }
    return fromUtf8Lossy(out.toArray())
}

func webQueryParam(query: String, name: String): String {
    if (query.isEmpty()) {
        return ""
    }
    for (pair in query.split("&")) {
        match (pair.indexOf("=")) {
            case Some(eq) =>
                if (webUrlDecode(pair[..eq]) == name) {
                    return webUrlDecode(pair[eq + 1..])
                }
            case None =>
                if (webUrlDecode(pair) == name) {
                    return ""
                }
        }
    }
    return ""
}

func webQueryHas(query: String, name: String): Bool {
    if (query.isEmpty()) {
        return false
    }
    for (pair in query.split("&")) {
        match (pair.indexOf("=")) {
            case Some(eq) =>
                if (webUrlDecode(pair[..eq]) == name) {
                    return true
                }
            case None =>
                if (webUrlDecode(pair) == name) {
                    return true
                }
        }
    }
    return false
}

// ------------------------------ 响应构造 ------------------------------

func webStatusReason(status: Int64): String {
    match (status) {
        case 200 => return "OK"
        case 204 => return "No Content"
        case 400 => return "Bad Request"
        case 403 => return "Forbidden"
        case 404 => return "Not Found"
        case 405 => return "Method Not Allowed"
        case 409 => return "Conflict"
        case 413 => return "Payload Too Large"
        case 415 => return "Unsupported Media Type"
        case 500 => return "Internal Server Error"
        case _ => return "OK"
    }
}

func webJson(status: Int64, payload: JsonValue): WebResponse {
    return WebResponse(status, "application/json; charset=utf-8", Json.pretty(payload), "")
}

func webError(status: Int64, code: String, message: String): WebResponse {
    let o = Json.obj()
    Json.set(o, "error", Json.of(true))
    Json.set(o, "code", Json.of(code))
    Json.set(o, "message", Json.of(message))
    return webJson(status, o)
}

/// 控制台页面的 CSP：脚本/样式/连接都只许同源；帧只许同源（图谱页 iframe）。
/// 页面本身没有任何内联脚本与内联事件处理（/app.js 走外链），所以 script-src 可以不给 unsafe-inline。
let WEB_PAGE_CSP: String = "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; frame-src 'self'; base-uri 'none'; form-action 'none'\r\n"
/// 图谱产物是自包含 HTML（自带内联脚本与样式）——只限制别被别的站点嵌套。
let WEB_GRAPH_HEADERS: String = "Content-Security-Policy: frame-ancestors 'self'\r\n"

func webJsonBody(req: WebRequest): JsonValue {
    let trimmed = req.body.trimAscii()
    if (trimmed.isEmpty()) {
        return Json.obj()
    }
    match (Json.parse(trimmed)) {
        case Some(j) =>
            match (j) {
                case JObj(_) => return j
                case _ => throw DgError.usage(T("request body must be a JSON object", "请求体必须是 JSON 对象"))
            }
        case None => throw DgError.usage(T("request body is not valid JSON", "请求体不是合法 JSON"))
    }
}

func webRequiredProject(body: JsonValue, key: String): ProjectEntry {
    let ref = Json.strAt(body, key, "").trimAscii()
    if (ref.isEmpty()) {
        throw DgError.usage(T("${key} is required", "缺少 ${key} 字段"))
    }
    return requireProject(ref)
}

/// 读路径的项目选择：给了 project 就精确解析（弱引用规则同 CLI），没给 = 全部未停用项目
/// （与 `cambium status` / `velocity` 无参数时的 resolveTargets(rest, true) 同口径）。
func webSelectTargets(reg: Registry, ref: String, includeDisabledWhenAll: Bool): ArrayList<ProjectEntry> {
    let out = ArrayList<ProjectEntry>()
    if (!ref.isEmpty()) {
        out.add(requireProject(ref))
        return out
    }
    for (p in reg.projects) {
        if (includeDisabledWhenAll && p.disabled) {
            continue
        }
        out.add(p)
    }
    return out
}

func webGraphPath(p: ProjectEntry, kind: String): String {
    let sp = StorePaths(p.id)
    if (kind == "arch") {
        return sp.dir + "/render/arch.html"
    }
    return sp.dir + "/render/index.html"
}

func webErrSnippet(kind: String): String {
    if (kind == "arch") {
        return T("Architecture graph has not been generated yet. Run `cambium render arch <project>` or use the Generate button in the console.", "架构图谱尚未生成。运行 `cambium render arch <项目>`，或点控制台里的「生成」按钮。")
    }
    return T("Code graph has not been generated yet. Run `cambium render index --confidence <project>` or use the Generate button in the console.", "代码图谱尚未生成。运行 `cambium render index --confidence <项目>`，或点控制台里的「生成」按钮。")
}

// ------------------------------ 路由 ------------------------------

func webHandle(req: WebRequest, port: Int64): WebResponse {
    let host = webHeader(req.headers, "host")
    if (!webHostAllowed(host)) {
        return webError(403, "FORBIDDEN_HOST", T("Host is not a loopback name: ${host}", "Host 不是回环地址：${host}"))
    }
    if (req.method == "POST") {
        let origin = webHeader(req.headers, "origin")
        if (!webOriginAllowed(origin, port)) {
            return webError(403, "FORBIDDEN_ORIGIN", T("Cross-origin POST is rejected", "拒绝跨源 POST"))
        }
        let site = webHeader(req.headers, "sec-fetch-site").toAsciiLower()
        if (!site.isEmpty() && site != "same-origin" && site != "none") {
            return webError(403, "FORBIDDEN_ORIGIN", T("Cross-site POST is rejected", "拒绝跨站 POST"))
        }
        let ct = webHeader(req.headers, "content-type")
        if (!webContentTypeJson(ct)) {
            return webError(415, "UNSUPPORTED_MEDIA_TYPE", T("Content-Type must be application/json (got: ${ct})", "Content-Type 必须是 application/json（收到：${ct}）"))
        }
    }
    try {
        return webRoute(req, port)
    } catch (e: DgError) {
        return webError(webErrorStatus(e.code), e.code, e.message)
    } catch (e: Exception) {
        return webError(500, "INTERNAL", e.message)
    }
}

func webRoute(req: WebRequest, port: Int64): WebResponse {
    let path = req.path
    if (req.method == "GET") {
        if (path == "/" || path == "/index.html") {
            return WebResponse(200, "text/html; charset=utf-8", webConsoleHtml(), WEB_PAGE_CSP)
        }
        if (path == "/app.css") {
            return WebResponse(200, "text/css; charset=utf-8", webConsoleCss(), "")
        }
        if (path == "/app.js") {
            return WebResponse(200, "application/javascript; charset=utf-8", webConsoleJs(), "")
        }
        if (path == "/favicon.ico") {
            return WebResponse(204, "image/x-icon", "", "")
        }
        if (path == "/api/health") {
            return webApiHealth()
        }
        if (path == "/api/projects") {
            return webApiProjects()
        }
        if (path == "/api/status") {
            return webApiStatus(req)
        }
        if (path == "/api/dashboard") {
            return webApiDashboard()
        }
        if (path == "/api/velocity") {
            return webApiVelocity(req)
        }
        if (path == "/api/milestones") {
            return webApiMilestones(req)
        }
        if (path == "/api/journal") {
            return webApiJournal(req)
        }
        if (path == "/api/docs") {
            return webApiDocs(req)
        }
        if (path == "/api/git/log") {
            return webApiGitLog(req)
        }
        if (path == "/api/render/check") {
            return webApiRenderCheck(req)
        }
        if (path == "/api/graph") {
            return webApiGraph(req)
        }
        return webError(404, "NOT_FOUND", T("Unknown endpoint: ${path}", "未知接口：${path}"))
    }
    if (req.method == "POST") {
        if (path == "/api/update") {
            return webApiUpdate(req)
        }
        if (path == "/api/deep") {
            return webApiDeep(req)
        }
        if (path == "/api/track") {
            return webApiTrack(req)
        }
        if (path == "/api/git") {
            return webApiGit(req)
        }
        if (path == "/api/milestones") {
            return webApiMilestoneAction(req)
        }
        if (path == "/api/render") {
            return webApiRender(req)
        }
        return webError(404, "NOT_FOUND", T("Unknown endpoint: ${path}", "未知接口：${path}"))
    }
    let o = Json.obj()
    Json.set(o, "error", Json.of(true))
    Json.set(o, "code", Json.of("METHOD_NOT_ALLOWED"))
    Json.set(o, "message", Json.of(T("Only GET and POST are supported", "只支持 GET 与 POST")))
    return WebResponse(405, "application/json; charset=utf-8", Json.pretty(o), "Allow: GET, POST\r\n")
}

// ------------------------------ GET /api/* ------------------------------

func webApiHealth(): WebResponse {
    let o = Json.obj()
    Json.set(o, "ok", Json.of(true))
    Json.set(o, "engine", Json.of("cambium"))
    Json.set(o, "version", Json.of(ENGINE_VERSION))
    Json.set(o, "cangjie", Json.of(CANGJIE_SDK_VERSION))
    Json.set(o, "time", Json.of(nowIso()))
    let config = loadConfig()
    Json.set(o, "language", Json.of(config.language))
    let reg = loadRegistry()
    Json.set(o, "projects", Json.of(reg.projects.size))
    return webJson(200, o)
}

func webApiProjects(): WebResponse {
    let reg = loadRegistry()
    let arr = ArrayList<JsonValue>()
    for (p in reg.projects) {
        arr.add(p.toJson())
    }
    return webJson(200, JArr(arr))
}

func webApiStatus(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    let targets = webSelectTargets(loadRegistry(), ref, false)
    let (o, _) = statusEnvelope(targets, loadConfig())
    return webJson(200, o)
}

func webApiDashboard(): WebResponse {
    let reg = loadRegistry()
    let dash = buildDashboard(reg.projects, loadConfig())
    return webJson(200, dash)
}

func webApiVelocity(req: WebRequest): WebResponse {
    var weeks: Int64 = VELOCITY_WEEKS
    let ws = webQueryParam(req.query, "weeks").trimAscii()
    if (!ws.isEmpty()) {
        weeks = parseIntStrict(ws, "--weeks")
        if (weeks < 2 || weeks > 52) {
            throw DgError.usage(T("weeks expects an integer in 2..52: ${ws}", "weeks 需要 2..52 的整数：${ws}"))
        }
    }
    let ref = webQueryParam(req.query, "project").trimAscii()
    let targets = webSelectTargets(loadRegistry(), ref, false)
    let results = ArrayList<JsonValue>()
    for (p in targets) {
        results.add(velocityPayload(p, "", weeks, VELOCITY_SCAN_LIMIT))
    }
    return webJson(200, multiProjectEnvelope(results))
}

func webApiMilestones(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    // 与 `milestone list` 同口径：不指定项目时连已停用项目也进列表（由 selection 统计 excludedDisabled）
    let projects = webSelectTargets(loadRegistry(), ref, true)
    let (items, orphans, excludedDisabled, msLabel, readCount) = milestoneListOf(projects)
    return webJson(200, milestoneListEnvelope(items, orphans, excludedDisabled, msLabel, readCount))
}

func webApiJournal(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    let branch = webQueryParam(req.query, "branch")
    var limit: Int64 = JOURNAL_DEFAULT_LIMIT
    let ls = webQueryParam(req.query, "limit").trimAscii()
    if (!ls.isEmpty()) {
        limit = parseIntStrict(ls, "--limit")
        if (limit <= 0) {
            throw DgError.usage(T("limit expects a positive integer: ${ls}", "limit 需要正整数：${ls}"))
        }
    }
    let targets = webSelectTargets(loadRegistry(), ref, false)
    let (env, _, _, _) = journalJsonEnvelope(targets, branch, limit)
    return webJson(200, env)
}

func webApiDocs(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    if (ref.isEmpty()) {
        throw DgError.usage(T("project is required", "缺少 project 参数"))
    }
    let p = requireProject(ref)
    let targets = ArrayList<ProjectEntry>([p])
    return webJson(200, docsPayload(targets, loadConfig()))
}

func webApiGitLog(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    if (ref.isEmpty()) {
        throw DgError.usage(T("project is required", "缺少 project 参数"))
    }
    let p = requireProject(ref)
    var limit: Int64 = 50
    let ls = webQueryParam(req.query, "limit").trimAscii()
    if (!ls.isEmpty()) {
        limit = parseIntStrict(ls, "--limit")
        if (limit <= 0 || limit > 500) {
            throw DgError.usage(T("limit expects an integer in 1..500: ${ls}", "limit 需要 1..500 的整数：${ls}"))
        }
    }
    return webJson(200, gitLogPayload(p, limit))
}

func webRenderCheckPayload(p: ProjectEntry, kind: String): JsonValue {
    let path = webGraphPath(p, kind)
    let exists = fileExists(path)
    let o = Json.obj()
    Json.set(o, "ok", Json.of(true))
    Json.set(o, "artifact", Json.of(kind))
    Json.set(o, "exists", Json.of(exists))
    // path 只在存在时给：缺席给空串等于把「没有」说成一个位置（与 CLI render check 同口径）
    Json.set(o, "path", Json.of(if (exists) { path } else { "" }))
    return o
}

func webApiRenderCheck(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    if (ref.isEmpty()) {
        throw DgError.usage(T("project is required", "缺少 project 参数"))
    }
    let p = requireProject(ref)
    let kind = webQueryParam(req.query, "kind").trimAscii()
    if (kind != "arch" && kind != "index") {
        throw DgError.usage(T("kind must be arch | index (got: ${kind})", "kind 只能是 arch | index（收到：${kind}）"))
    }
    return webJson(200, webRenderCheckPayload(p, kind))
}

func webApiGraph(req: WebRequest): WebResponse {
    let ref = webQueryParam(req.query, "project").trimAscii()
    if (ref.isEmpty()) {
        throw DgError.usage(T("project is required", "缺少 project 参数"))
    }
    let p = requireProject(ref)
    let kind = webQueryParam(req.query, "kind").trimAscii()
    if (kind != "arch" && kind != "index") {
        throw DgError.usage(T("kind must be arch | index (got: ${kind})", "kind 只能是 arch | index（收到：${kind}）"))
    }
    let path = webGraphPath(p, kind)
    match (readFileText(path)) {
        case Some(html) => return WebResponse(200, "text/html; charset=utf-8", html, WEB_GRAPH_HEADERS)
        case None =>
            // 给 iframe 一个自解释的空状态页（比 JSON 404 更像页面）
            let title = if (kind == "arch") { T("Architecture graph not generated", "架构图谱尚未生成") } else { T("Code graph not generated", "代码图谱尚未生成") }
            let msg = webErrSnippet(kind)
            let html = "<!DOCTYPE html>\n<html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><title>${title}</title>" +
                "<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#080d17;color:#91a5bd;" +
                "font:15px/1.7 -apple-system,'PingFang SC','Microsoft YaHei',sans-serif}div{max-width:520px;padding:28px 32px;border:1px solid #22334a;" +
                "border-radius:14px;background:#0f1826;text-align:center}b{display:block;color:#e6f0ff;font-size:17px;margin-bottom:8px}</style></head>" +
                "<body><div><b>${title}</b>${msg}</div></body></html>"
            return WebResponse(404, "text/html; charset=utf-8", html, WEB_GRAPH_HEADERS)
    }
}

// ------------------------------ POST /api/* ------------------------------

func webApiUpdate(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let p = webRequiredProject(b, "project")
    let config = loadConfig()
    let opts = UpdateOptions()
    opts.mode = "shallow"
    opts.dryRun = Json.boolAt(b, "dryRun", false)
    let docs = Json.strAt(b, "docs", "")
    if (!docs.isEmpty()) {
        if (docs != "readme" && docs != "agent") {
            throw DgError.usage(T("docs must be readme | agent (got: ${docs})", "docs 只能是 readme | agent（收到：${docs}）"))
        }
        opts.docs = docs
        opts.skipDocs = false
    } else {
        opts.skipDocs = true
    }
    opts.source = "web"
    let r = runUpdate(p, config, opts)
    return webJson(200, updateResultToJson(r))
}

func webApiDeep(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let p = webRequiredProject(b, "project")
    let config = loadConfig()
    let opts = DeepOptions()
    let scope = Json.strAt(b, "scope", "")
    opts.scope = if (scope.isEmpty()) { "all" } else { scope }
    validateDeepScope(opts.scope)
    opts.dryRun = Json.boolAt(b, "dryRun", false)
    opts.source = "web"
    let r = runDeep(p, config, opts)
    return webJson(200, deepResultToJson(r))
}

func webApiTrack(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let p = webRequiredProject(b, "project")
    let r = runTrack(p, loadConfig(), "web")
    return webJson(200, updateResultToJson(r))
}

func webApiGit(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let p = webRequiredProject(b, "project")
    let op = Json.strAt(b, "op", "").trimAscii()
    var opOk = false
    for (g in WEB_GIT_OPS) {
        if (g == op) {
            opOk = true
        }
    }
    if (!opOk) {
        throw DgError.usage(T("op must be one of ${joinStrings(WEB_GIT_OPS, "|")} (got: ${op})", "op 只能是 ${joinStrings(WEB_GIT_OPS, "|")}（收到：${op}）"))
    }
    let message = Json.strAt(b, "message", "")
    let paths = Json.strArrAt(b, "paths")
    let r = runGitOp(p.path, op, message, paths.toArray())
    let o = r.toJson()
    Json.set(o, "project", Json.of(p.name))
    return webJson(200, o)
}

func webApiMilestoneAction(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let action = Json.strAt(b, "action", "").trimAscii()
    let p = webRequiredProject(b, "project")
    if (action == "add") {
        let name = Json.strAt(b, "name", "").trimAscii()
        if (name.isEmpty()) {
            throw DgError.usage(T("name is required", "缺少 name 字段"))
        }
        let tag = Json.strAt(b, "tag", "")
        let date = Json.strAt(b, "targetDate", Json.strAt(b, "date", ""))
        let desc = Json.strAt(b, "description", Json.strAt(b, "desc", ""))
        let (m, created) = addMilestone(p.id, name, desc, date, tag)
        let o = Json.obj()
        Json.set(o, "project", Json.of(p.name))
        Json.set(o, "milestone", m.toJson())
        Json.set(o, "created", Json.of(created))
        return webJson(200, o)
    }
    if (action == "done" || action == "drop" || action == "reopen" || action == "open") {
        let name = Json.strAt(b, "name", "").trimAscii()
        if (name.isEmpty()) {
            throw DgError.usage(T("name is required", "缺少 name 字段"))
        }
        let status = if (action == "done") { "done" } else if (action == "drop") { "dropped" } else { "open" }
        if (!setMilestoneStatus(p.id, name, status)) {
            return webError(404, "NOT_FOUND", T("Milestone not found: ${name}", "未找到里程碑：${name}"))
        }
        // 回读实际生效状态（tag 达成自动完成的规则可能把写入压回 done）——与 CLI/MCP 同一口径
        let effective = effectiveMilestoneStatus(p, name, status)
        let o = Json.obj()
        Json.set(o, "project", Json.of(p.name))
        Json.set(o, "milestone", Json.of(name))
        Json.set(o, "requested", Json.of(status))
        Json.set(o, "status", Json.of(effective))
        Json.set(o, "applied", Json.of(effective == status))
        return webJson(200, o)
    }
    if (action == "remove") {
        let name = Json.strAt(b, "name", "").trimAscii()
        if (name.isEmpty()) {
            throw DgError.usage(T("name is required", "缺少 name 字段"))
        }
        if (!removeMilestone(p.id, name)) {
            return webError(404, "NOT_FOUND", T("Milestone not found: ${name}", "未找到里程碑：${name}"))
        }
        let o = Json.obj()
        Json.set(o, "project", Json.of(p.name))
        Json.set(o, "milestone", Json.of(name))
        Json.set(o, "removed", Json.of(true))
        return webJson(200, o)
    }
    throw DgError.usage(T("action must be add | done | reopen | drop | remove (got: ${action})", "action 只能是 add | done | reopen | drop | remove（收到：${action}）"))
}

func webApiRender(req: WebRequest): WebResponse {
    let b = webJsonBody(req)
    let p = webRequiredProject(b, "project")
    let kind = Json.strAt(b, "kind", "").trimAscii()
    let force = Json.boolAt(b, "force", false)
    if (kind == "arch") {
        return webJson(200, renderArchCore(p, force, ""))
    }
    if (kind == "index") {
        return webJson(200, renderIndexCore(p, Json.boolAt(b, "confidence", false), force, ""))
    }
    throw DgError.usage(T("kind must be arch | index (got: ${kind})", "kind 只能是 arch | index（收到：${kind}）"))
}

// ------------------------------ 连接与服务器 ------------------------------

func webWriteResponse(socket: TcpSocket, resp: WebResponse): Unit {
    let bodyBytes = resp.body.toArray()
    let sb = StringBuilder()
    sb.append("HTTP/1.1 ${resp.status} ${webStatusReason(resp.status)}\r\n")
    sb.append("Content-Type: ${resp.contentType}\r\n")
    sb.append("Content-Length: ${bodyBytes.size}\r\n")
    sb.append("Connection: close\r\n")
    sb.append("Cache-Control: no-store\r\n")
    sb.append("X-Content-Type-Options: nosniff\r\n")
    sb.append("Referrer-Policy: no-referrer\r\n")
    if (!resp.headers.isEmpty()) {
        sb.append(resp.headers)
    }
    sb.append("\r\n")
    try {
        socket.write(sb.toString().toArray())
        if (bodyBytes.size > 0) {
            socket.write(bodyBytes)
        }
    } catch (e: Exception) {
        Log.debug("web: write response failed: ${e.message}")
    }
}

func webServeConnection(socket: TcpSocket, port: Int64): Unit {
    socket.readTimeout = Duration.second * 10
    let buf = Array<Byte>(8192, repeat: 0u8)
    var raw = ArrayList<UInt8>()
    var headerEnd: Int64 = -1
    while (headerEnd < 0 && raw.size <= WEB_MAX_HEADER) {
        let n = socket.read(buf)
        if (n <= 0) {
            return
        }
        var i: Int64 = 0
        while (i < n) {
            raw.add(buf[i])
            i += 1
        }
        headerEnd = webFindHeaderEnd(raw)
    }
    if (headerEnd < 0) {
        webWriteResponse(socket, webError(400, "BAD_REQUEST", T("Request header is missing or too large", "请求头缺失或过大")))
        return
    }
    let headText = fromUtf8Lossy(raw[..headerEnd].toArray())
    let head = match (webParseHead(headText)) {
        case Some(h) => h
        case None =>
            webWriteResponse(socket, webError(400, "BAD_REQUEST", T("Malformed request line", "请求行格式不对")))
            return
    }
    let clText = webHeader(head.headers, "content-length")
    var len: Int64 = 0
    if (!clText.isEmpty()) {
        match (webParseLength(clText)) {
            case Some(n) =>
                if (n > WEB_MAX_BODY) {
                    webWriteResponse(socket, webError(413, "PAYLOAD_TOO_LARGE", T("Request body exceeds 1 MB", "请求体超过 1MB 上限")))
                    return
                }
                len = n
            case None =>
                webWriteResponse(socket, webError(400, "BAD_REQUEST", T("Invalid Content-Length", "Content-Length 不合法")))
                return
        }
    }
    let total = headerEnd + 4 + len
    while (Int64(raw.size) < total) {
        let n = socket.read(buf)
        if (n <= 0) {
            break
        }
        var i: Int64 = 0
        while (i < n) {
            raw.add(buf[i])
            i += 1
        }
    }
    if (Int64(raw.size) < total) {
        webWriteResponse(socket, webError(400, "BAD_REQUEST", T("Request body is incomplete", "请求体不完整")))
        return
    }
    var body = ""
    if (len > 0) {
        body = fromUtf8Lossy(raw[(headerEnd + 4)..total].toArray())
    }
    let req = WebRequest(head.method, head.path, head.query, head.headers, body)
    let resp = webHandle(req, port)
    if (Log.isVerbose()) {
        Log.debug("web: ${req.method} ${req.path} -> ${resp.status}")
    }
    webWriteResponse(socket, resp)
}

/// 打开默认浏览器（尽力而为；失败不致命）。Linux 用 xdg-open，macOS 用 open。
func webOpenBrowser(url: String): Unit {
    let candidates = ArrayList<String>()
    if (commandExists("xdg-open")) {
        candidates.add("xdg-open")
    }
    if (commandExists("open")) {
        candidates.add("open")
    }
    for (cmdName in candidates) {
        let r = execCapture(cmdName, [url], None, 5000)
        if (r.ok()) {
            return
        }
    }
    Log.debug("web: could not open a browser automatically; open the URL manually")
}

func cmdWeb(rest: ArrayList<String>, ctx: CliContext): Int64 {
    let refs = positionalsOnly(rest, VALUE_FLAGS)
    rejectExtraPositionals("web", refs, 0)
    var port: Int64 = WEB_DEFAULT_PORT
    match (flagValue(rest, "--port")) {
        case Some(v) =>
            port = parseIntStrict(v, "--port")
            if (port < 1 || port > 65535) {
                throw DgError.usage(T("--port expects an integer in 1..65535: ${v}", "--port 需要 1..65535 的整数：${v}"))
            }
        case None => ()
    }
    let openBrowser = hasFlag(rest, "--open")
    var server: TcpServerSocket
    try {
        let s = TcpServerSocket(bindAt: webBindAddress(port))
        s.reuseAddress = true
        s.bind()
        server = s
    } catch (e: Exception) {
        throw DgError("WEB_BIND_FAILED",
            T("Cannot listen on ${WEB_BIND_HOST}:${port} (${e.message}). Is another `cambium web` already running? Try --port <other>.",
              "无法监听 ${WEB_BIND_HOST}:${port}（${e.message}）。是不是已经有一个 `cambium web` 在跑？可用 --port <其它端口>。"),
            1, None)
    }
    let url = "http://${WEB_BIND_HOST}:${port}/"
    Log.ok(T("Cambium web console: ${url}", "Cambium 网页控制台：${url}"))
    Log.info(T("  loopback only (127.0.0.1) · Ctrl+C to stop", "  仅本机可访问（127.0.0.1）· 按 Ctrl+C 停止"))
    if (openBrowser) {
        webOpenBrowser(url)
    }
    while (true) {
        var socket: Option<TcpSocket> = None
        try {
            socket = Some(server.accept())
        } catch (e: Exception) {
            Log.error(T("accept failed: ${e.message}", "accept 失败：${e.message}"))
            continue
        }
        match (socket) {
            case Some(s) =>
                try {
                    webServeConnection(s, port)
                } catch (e: Exception) {
                    Log.debug("web: connection error: ${e.message}")
                }
                try {
                    s.close()
                } catch (e: Exception) {
                    ()
                }
            case None => ()
        }
    }
    return 0
}
