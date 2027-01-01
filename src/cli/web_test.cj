// CLI 层测试：本地网页控制台（cambium web）。
// 覆盖三层：
//   · HTTP 解析与查询串解码（纯函数，不碰 socket / 磁盘）
//   · 回环安全边界（Host / Origin / Sec-Fetch-Site / Content-Type / 方法）
//   · 真实 store 上的读 / 写路由（隔离 DEEPGIT_HOME + 临时 git 仓库）
package cambium.cli

import std.collection.*
import std.convert.*
import std.env.*
import std.unittest.*
import std.unittest.testmacro.*
import cambium.flow.*
import cambium.kernel.*
import cambium.util.*
import cambium.dendro.*

// ------------------------------ 测试工具 ------------------------------

func webUtf8(s: String): ArrayList<UInt8> {
    let out = ArrayList<UInt8>()
    for (b in s.toArray()) {
        out.add(b)
    }
    return out
}

func webTestReq(method: String, path: String, query: String, headers: Array<(String, String)>, body: String): WebRequest {
    let h = HashMap<String, String>()
    for ((k, v) in headers) {
        h[k] = v
    }
    return WebRequest(method, path, query, h, body)
}

func webTestGet(path: String, query: String): WebRequest {
    return webTestReq("GET", path, query, [("host", "127.0.0.1:7777")], "")
}

func webTestPost(path: String, body: String): WebRequest {
    return webTestReq("POST", path, "", [
        ("host", "127.0.0.1:7777"),
        ("origin", "http://127.0.0.1:7777"),
        ("content-type", "application/json"),
    ], body)
}

// ------------------------------ HTTP 解析 ------------------------------

@Test
func testWebParseRequestReadsHeadQueryAndBody(): Unit {
    let body = "{\"project\":\"demo\"}"
    let rawText = "POST /api/track?project=demo%20x&n=1 HTTP/1.1\r\nHost: 127.0.0.1:7777\r\n" +
        "Content-Type: application/json\r\nContent-Length: ${body.size}\r\n\r\n${body}"
    let parsed = webParseRequest(webUtf8(rawText))
    @Assert(parsed.isSome())
    let req = parsed.getOrThrow()
    @Assert(req.method == "POST")
    @Assert(req.path == "/api/track")
    @Assert(req.query == "project=demo%20x&n=1")
    @Assert(webHeader(req.headers, "host") == "127.0.0.1:7777")
    @Assert(webHeader(req.headers, "content-type") == "application/json")
    @Assert(req.body == body)

    // GET 没有 body
    let getRaw = webParseRequest(webUtf8("GET /?x=1 HTTP/1.1\r\nHost: 127.0.0.1:7777\r\n\r\n"))
    @Assert(getRaw.isSome())
    @Assert(getRaw.getOrThrow().method == "GET")
    @Assert(getRaw.getOrThrow().path == "/")
    @Assert(getRaw.getOrThrow().query == "x=1")
    @Assert(getRaw.getOrThrow().body == "")

    // body 不完整（Content-Length 比实际多 1）
    let incomplete = "POST /api/track HTTP/1.1\r\nContent-Length: ${body.size + 1}\r\n\r\n${body}"
    @Assert(webParseRequest(webUtf8(incomplete)).isNone())
    // 缺头终止符
    @Assert(webParseRequest(webUtf8("GET / HTTP/1.1\r\nHost: x\r\n")).isNone())
    // 超限 Content-Length（不读 body 直接拒绝）：绝不能按它去分配/等待
    @Assert(webParseRequest(webUtf8("POST /api/track HTTP/1.1\r\nContent-Length: 2000000\r\n\r\n")).isNone())
    // 非数字 Content-Length
    @Assert(webParseRequest(webUtf8("POST /api/track HTTP/1.1\r\nContent-Length: abc\r\n\r\n")).isNone())
    // 请求行不合法 / 路径不以 / 开头
    @Assert(webParseRequest(webUtf8("BADLINE\r\nHost: x\r\n\r\n")).isNone())
    @Assert(webParseRequest(webUtf8("GET foo HTTP/1.1\r\nHost: x\r\n\r\n")).isNone())
}

@Test
func testWebQueryParamDecodesUtf8AndPlus(): Unit {
    let q = "project=my%20proj&x=a+b&y=%E4%B8%AD%E6%96%87"
    @Assert(webQueryParam(q, "project") == "my proj")
    @Assert(webQueryParam(q, "x") == "a b")
    @Assert(webQueryParam(q, "y") == "中文")
    @Assert(webQueryParam(q, "missing") == "")
    @Assert(webQueryParam("", "a") == "")
    // 非法转义原样保留（不崩、不吞字符）
    @Assert(webQueryParam("a=%ZZ&b=%2", "a") == "%ZZ")
    @Assert(webQueryParam("a=%ZZ&b=%2", "b") == "%2")
    // 无值参数
    @Assert(webQueryHas("a=1&flag", "flag"))
    @Assert(webQueryParam("flag", "flag") == "")
    @Assert(!webQueryHas("a=1", "b"))
}

// ------------------------------ 安全边界 ------------------------------

@Test
func testWebHostOriginAndBindBoundaries(): Unit {
    // Host：只接受回环名（挡 DNS rebinding），缺失放行（原始本机客户端）
    @Assert(webHostAllowed("127.0.0.1:7777"))
    @Assert(webHostAllowed("localhost:7777"))
    @Assert(webHostAllowed("[::1]:7777"))
    @Assert(webHostAllowed(""))
    @Assert(!webHostAllowed("evil.com"))
    @Assert(!webHostAllowed("127.0.0.1.evil.com:7777"))
    @Assert(!webHostAllowed("localhost.evil.com"))

    // Origin：只接受同源（本机 + 本端口），缺 Origin 放行（curl）
    @Assert(webOriginAllowed("http://127.0.0.1:7777", 7777))
    @Assert(webOriginAllowed("http://localhost:7777", 7777))
    @Assert(webOriginAllowed("", 7777))
    @Assert(!webOriginAllowed("http://evil.com", 7777))
    @Assert(!webOriginAllowed("http://127.0.0.1:7778", 7777))
    @Assert(!webOriginAllowed("https://127.0.0.1:7777", 7777))
    @Assert(!webOriginAllowed("null", 7777))

    // 监听地址必须是回环
    @Assert(webBindAddress(7777).toString().startsWith("127.0.0.1:"))
    // Content-Type 判定
    @Assert(webContentTypeJson("application/json"))
    @Assert(webContentTypeJson("application/json; charset=utf-8"))
    @Assert(!webContentTypeJson("text/plain"))
    @Assert(!webContentTypeJson(""))
}

@Test
func testWebHandleRejectsCrossOriginAndUnsupportedRequests(): Unit {
    // Host 非回环 → 403
    @Assert(webHandle(webTestReq("GET", "/api/health", "", [("host", "evil.com")], ""), 7777).status == 403)
    @Assert(webHandle(webTestReq("GET", "/api/health", "", [("host", "127.0.0.1.evil.com")], ""), 7777).status == 403)
    // 跨源 POST → 403（即使 Content-Type 合法）
    @Assert(webHandle(webTestReq("POST", "/api/track", "", [
        ("host", "127.0.0.1:7777"), ("origin", "http://evil.com"), ("content-type", "application/json"),
    ], "{}"), 7777).status == 403)
    // Sec-Fetch-Site 不是同源 → 403
    @Assert(webHandle(webTestReq("POST", "/api/track", "", [
        ("host", "127.0.0.1:7777"), ("sec-fetch-site", "cross-site"), ("content-type", "application/json"),
    ], "{}"), 7777).status == 403)
    // 非 JSON 的写请求 → 415（simple-request CSRF 的第二道闸）
    @Assert(webHandle(webTestReq("POST", "/api/track", "", [
        ("host", "127.0.0.1:7777"), ("content-type", "text/plain"),
    ], "{}"), 7777).status == 415)
    // 不支持的方法 → 405
    @Assert(webHandle(webTestReq("DELETE", "/api/health", "", [("host", "127.0.0.1:7777")], ""), 7777).status == 405)
    // 未知端点 → 404 JSON
    let nf = webHandle(webTestGet("/api/nope", ""), 7777)
    @Assert(nf.status == 404)
    @Assert(nf.contentType.startsWith("application/json"))
    @Assert(Json.boolAt(Json.parse(nf.body).getOrThrow(), "error", false))
}

// ------------------------------ 页面资产 ------------------------------

@Test
func testWebConsoleAssetsAreSelfContainedAndServed(): Unit {
    let html = webConsoleHtml()
    let css = webConsoleCss()
    let js = webConsoleJs()
    // 壳页引用同源外链资源（CSP 才能不给 script-src unsafe-inline）
    @Assert(html.contains("<link rel=\"stylesheet\" href=\"/app.css\">"))
    @Assert(html.contains("<script src=\"/app.js\"></script>"))
    @Assert(html.contains("id=\"view\""))
    // 离线可用：三份资源里都没有外链
    @Assert(!html.contains("http://") && !html.contains("https://"))
    @Assert(!css.contains("http://") && !css.contains("https://"))
    @Assert(!js.contains("http://") && !js.contains("https://"))
    @Assert(css.size > 1000 && js.size > 1000)

    let h = webHandle(webTestGet("/", ""), 7777)
    @Assert(h.status == 200)
    @Assert(h.contentType.startsWith("text/html"))
    @Assert(h.headers.contains("default-src 'none'"))
    @Assert(h.headers.contains("script-src 'self'"))
    let c = webHandle(webTestGet("/app.css", ""), 7777)
    @Assert(c.status == 200 && c.contentType.startsWith("text/css"))
    let j = webHandle(webTestGet("/app.js", ""), 7777)
    @Assert(j.status == 200 && j.contentType.contains("javascript"))
    @Assert(webHandle(webTestGet("/favicon.ico", ""), 7777).status == 204)
}

@Test
func testWebConsoleJsReferencesOnlyServedEndpoints(): Unit {
    // JS 里引用的每个 /api/* 必须在服务端路由里真的有字面量——单向漂移（页面召唤一个不存在的接口）会红。
    let js = webConsoleJs()
    let server = readFileTextChecked("src/cli/web.cj").getOrThrow()
    let endpoints = ["/api/health", "/api/projects", "/api/status", "/api/dashboard", "/api/velocity",
        "/api/milestones", "/api/journal", "/api/docs", "/api/git/log", "/api/render/check",
        "/api/graph", "/api/update", "/api/deep", "/api/track", "/api/git", "/api/render"]
    for (ep in endpoints) {
        @Assert(js.contains("'" + ep) || js.contains("\"" + ep))
        @Assert(server.contains("\"" + ep + "\""))
    }
}

// ------------------------------ 命令行参数 ------------------------------

@Test
func testWebCommandRejectsBadArgumentsBeforeBinding(): Unit {
    let cases: Array<Array<String>> = [["--port", "0"], ["--port", "70000"], ["--port", "abc"], ["extra"]]
    var threwCount = 0
    for (args in cases) {
        let list = ArrayList<String>()
        for (a in args) {
            list.add(a)
        }
        let ctx = CliContext(ArrayList<String>(["web"]))
        var threw = false
        try {
            cmdWeb(list, ctx)
        } catch (e: DgError) {
            threw = true
            threwCount += 1
            @Assert(e.code == "USAGE")
            @Assert(e.exitCode == 2)
        }
        @Assert(threw)
    }
    @Assert(threwCount == cases.size)
}

// ------------------------------ 真实 store 上的路由 ------------------------------

@Test
func testWebApiReadsAndWritesAgainstARealStore(): Unit {
    let base = "/tmp/deepgit-web-api-${nowMillis()}"
    let testHome = base + "-home"
    let repoDir = base + "-repo"
    ensureDir(testHome)
    ensureDir(repoDir)
    enterTestHome(testHome)
    try {
        gitRun(repoDir, ["init", "-b", "main"], false)
        gitRun(repoDir, ["config", "user.name", "t"], false)
        gitRun(repoDir, ["config", "user.email", "t@t"], false)
        writeFileAtomic(repoDir + "/README.md", "# alpha\n")
        writeFileAtomic(repoDir + "/a.txt", "a")
        gitRun(repoDir, ["add", "."], false)
        gitRun(repoDir, ["commit", "-m", "feat: init"], false)
        let (p, added) = addProject(repoDir, "alpha", ArrayList<String>(), testHome)
        @Assert(added)
        let tr = runTrack(p, loadConfig(), "test")
        @Assert(tr.ok)

        // GET /api/status?project=alpha：与 status --json 同 envelope
        let stResp = webHandle(webTestGet("/api/status", "project=alpha"), 7777)
        @Assert(stResp.status == 200)
        let st = Json.parse(stResp.body).getOrThrow()
        @Assert(Json.arrAt(st, "projects").size == 1)
        @Assert(Json.strAt(Json.arrAt(st, "projects")[0], "name", "") == "alpha")
        @Assert(Json.has(st, "summary"))
        @Assert(Json.has(st, "language"))

        // GET /api/dashboard
        let dash = Json.parse(webHandle(webTestGet("/api/dashboard", ""), 7777).body).getOrThrow()
        @Assert(Json.intAt(Json.getOr(dash, "projects"), "listed", 0) == 1)

        // GET /api/velocity
        let vel = Json.parse(webHandle(webTestGet("/api/velocity", "project=alpha&weeks=4"), 7777).body).getOrThrow()
        @Assert(Json.boolAt(vel, "ok", false))
        @Assert(Json.arrAt(vel, "weeks").size == 4)

        // GET /api/journal
        let jr = Json.parse(webHandle(webTestGet("/api/journal", "project=alpha&limit=5"), 7777).body).getOrThrow()
        @Assert(Json.arrAt(jr, "entries").size >= 1)
        @Assert(Json.intAt(jr, "limit", 0) == 5)

        // GET /api/docs
        let docs = Json.parse(webHandle(webTestGet("/api/docs", "project=alpha"), 7777).body).getOrThrow()
        @Assert(Json.strAt(docs, "project", "") == "alpha")
        @Assert(Json.arrAt(docs, "docs").size == 1)

        // GET /api/git/log
        let gl = Json.parse(webHandle(webTestGet("/api/git/log", "project=alpha&limit=5"), 7777).body).getOrThrow()
        @Assert(Json.boolAt(gl, "ok", false))
        @Assert(Json.arrAt(gl, "commits").size == 1)

        // 里程碑：add → list → done → remove（走真实 store，与 CLI 同一锁与校验）
        let addResp = webHandle(webTestPost("/api/milestones",
            "{\"action\":\"add\",\"project\":\"alpha\",\"name\":\"v1\",\"tag\":\"v1.0\",\"targetDate\":\"2027-02-01\"}"), 7777)
        @Assert(addResp.status == 200)
        @Assert(Json.boolAt(Json.parse(addResp.body).getOrThrow(), "created", false))
        let msList = Json.parse(webHandle(webTestGet("/api/milestones", "project=alpha"), 7777).body).getOrThrow()
        @Assert(Json.strAt(msList, "storeHealth", "") == "ok")
        @Assert(Json.arrAt(msList, "milestones").size == 1)
        let doneResp = webHandle(webTestPost("/api/milestones", "{\"action\":\"done\",\"project\":\"alpha\",\"name\":\"v1\"}"), 7777)
        @Assert(doneResp.status == 200)
        let doneJson = Json.parse(doneResp.body).getOrThrow()
        @Assert(Json.strAt(doneJson, "status", "") == "done")
        @Assert(Json.boolAt(doneJson, "applied", false))
        let rmResp = webHandle(webTestPost("/api/milestones", "{\"action\":\"remove\",\"project\":\"alpha\",\"name\":\"v1\"}"), 7777)
        @Assert(rmResp.status == 200)
        @Assert(Json.boolAt(Json.parse(rmResp.body).getOrThrow(), "removed", false))

        // POST /api/git（只读 status）
        let gitResp = webHandle(webTestPost("/api/git", "{\"project\":\"alpha\",\"op\":\"status\"}"), 7777)
        @Assert(gitResp.status == 200)
        @Assert(Json.boolAt(Json.parse(gitResp.body).getOrThrow(), "ok", false))

        // POST /api/track
        let trackResp = webHandle(webTestPost("/api/track", "{\"project\":\"alpha\"}"), 7777)
        @Assert(trackResp.status == 200)
        @Assert(Json.boolAt(Json.parse(trackResp.body).getOrThrow(), "ok", false))

        // POST /api/render（arch）→ check → /api/graph 取到自包含 HTML
        let renderResp = webHandle(webTestPost("/api/render", "{\"project\":\"alpha\",\"kind\":\"arch\",\"force\":true}"), 7777)
        @Assert(renderResp.status == 200)
        let rj = Json.parse(renderResp.body).getOrThrow()
        @Assert(Json.strAt(rj, "project", "") == "alpha")
        @Assert(Json.strAt(rj, "path", "").endsWith("render/arch.html"))
        let chk = Json.parse(webHandle(webTestGet("/api/render/check", "project=alpha&kind=arch"), 7777).body).getOrThrow()
        @Assert(Json.boolAt(chk, "exists", false))
        let graph = webHandle(webTestGet("/api/graph", "project=alpha&kind=arch"), 7777)
        @Assert(graph.status == 200)
        @Assert(graph.contentType.startsWith("text/html"))
        @Assert(graph.body.size > 1000)
        @Assert(graph.body.toAsciiLower().contains("<html"))
        // 未生成的 index 图谱：/api/graph 404 页面 + check 说 exists=false
        let chkIdx = Json.parse(webHandle(webTestGet("/api/render/check", "project=alpha&kind=index"), 7777).body).getOrThrow()
        @Assert(!Json.boolAt(chkIdx, "exists", true))
        let missingGraph = webHandle(webTestGet("/api/graph", "project=alpha&kind=index"), 7777)
        @Assert(missingGraph.status == 404)
        @Assert(missingGraph.contentType.startsWith("text/html"))

        // 错误边界：项目不存在 → 404 NOT_FOUND；scope 拼错 → 400 USAGE；kind 越界 → 400
        let nf = webHandle(webTestGet("/api/status", "project=doesnotexist"), 7777)
        @Assert(nf.status == 404)
        @Assert(Json.strAt(Json.parse(nf.body).getOrThrow(), "code", "") == "NOT_FOUND")
        let badScope = webHandle(webTestPost("/api/deep", "{\"project\":\"alpha\",\"scope\":\"bogus\"}"), 7777)
        @Assert(badScope.status == 400)
        @Assert(Json.strAt(Json.parse(badScope.body).getOrThrow(), "code", "") == "USAGE")
        let badKind = webHandle(webTestGet("/api/graph", "project=alpha&kind=..%2F.."), 7777)
        @Assert(badKind.status == 400)
        // 请求体不是 JSON 对象 → 400
        let badBody = webHandle(webTestPost("/api/track", "[1,2]"), 7777)
        @Assert(badBody.status == 400)
    } finally {
        exitTestHome()
        removePathIfExists(base + "-home")
        removePathIfExists(base + "-repo")
    }
}
