// 进程执行：封装 git 等外部命令调用，返回结构化结果。
//
// 设计取舍：Cambium **只依赖「系统 git」一个必备二进制**，
// 其余能力（JSON/SHA256/Markdown）全部自研，保持零第三方依赖。
//
// ⚠️ 这里原来还封装了 `curlPostJson`（经 curl 发 HTTP POST），
// 头部也写着「只依赖 git 与 curl 两个必备二进制」——
// 那都是 **AI 层还在引擎里时**的遗留：AI 迁到客户端后，
// `curlPostJson` 零生产调用点，而 `doctor` 仍在把 curl 当前置条件报出来。
// 后果是没装 curl 的用户会在自检里看到「curl 缺失」，
// 去装一个根本没人用的二进制 —— **残留的依赖检查比没有检查更糟**。
// （它自己的测试也是恒真的：`@Assert(status == 0 || status > 0)`
//   对任何 Int64 都成立、`@Assert(body.size >= 0)` 同理，
//   那种测试永远不会红，属于"看起来在跑、实际什么都没验"。）
package cambium.util

import std.collection.*
import std.convert.*
import std.env.*
import std.fs.*
import std.process.*
import std.io.*
import std.sync.*
import std.time.*
import std.unittest.*
import std.unittest.testmacro.*

public class ExecResult {
    public let exitCode: Int64
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int64, stdout: String, stderr: String, timedOut: Bool) {
        this.exitCode = exitCode
        this.stdout = stdout
        this.stderr = stderr
        this.timedOut = timedOut
    }

    public func ok(): Bool {
        return this.exitCode == 0
    }
}

/// 测试用：能跑 `exec -a` 的 shell。`-a` 是 bash 扩展——macOS 的 /bin/sh 是 bash，
/// Linux 多是 dash（`sh -c 'exec -a …'` 直接报 "exec: -a: not found" 退出 127），
/// 于是「超时必须真的杀掉进程」这两条用例在 Linux 上根本超时不起来、恒红。
/// 这不是被测代码的问题，是测试脚本对 shell 方言的假设；显式挑 bash 即可。
func shellWithExecA(): String {
    return if (fileExists("/bin/bash")) { "/bin/bash" } else { "/bin/sh" }
}

/// 杀掉子进程之后，留给读取线程收尾的时间。
///
/// 这一段**在** timeoutMs 之外：等到我们决定要杀的时候，timeoutMs 已经用完了，
/// 读取线程还在等 EOF。不给这段时间就只能丢掉已经读到的数据。
/// 所以真实上界是 `timeoutMs + KILL_GRACE_MS`（单段，不是两段 2000）。
private const KILL_GRACE_MS: Int64 = 2000

/// GIT_SSH_COMMAND 的兜底值：只在用户**没有**自己设置时使用（M21）。
/// BatchMode 禁掉口令交互（ssh 会直接失败而不是挂住等输入），
/// ConnectTimeout=5 让连不上的Host在 5 秒内放弃而不是卡满整个超时预算。
/// ⚠️ 这是兜底不是覆盖：用户 export 的 ProxyJump / Host 别名 / 非标准端口
/// 必须原样传下去（见 execCapture 里那段注释）。
public const DEFAULT_SSH_COMMAND: String = "ssh -oBatchMode=yes -oConnectTimeout=5"

/// 子进程继承的环境变量白名单。
///
/// std.env 没有枚举全部变量的 API，只能逐个拷贝——于是这份名单就是「引擎的 git 与用户
/// shell 里的 git 行为是否一致」的边界。两类必须进来：
///   1. **收紧类**：用户用 `GIT_ALLOW_PROTOCOL` / `GIT_PROTOCOL_FROM_USER` 限制过协议
///      （封掉 ext:: / file:: 这类危险传输）时，不透传等于替用户把限制拆了——
///      引擎成了绕过用户安全配置的那条路。
///   2. **信任与身份类**：CA 证书（SSL_CERT_FILE / SSL_CERT_DIR / GIT_SSL_CA*）、
///      签名目录（GNUPGHOME）、配置间接层（GIT_CONFIG_GLOBAL/SYSTEM/NOSYSTEM）、
///      以及 GIT_AUTHOR_* / GIT_COMMITTER_* 身份。漏掉任何一项，表现都是
///      「shell 里能推、面板上不能推」或「提交署名不对」，而报错原因指向别处。
/// 有意不透传：GIT_TERMINAL_PROMPT / GIT_ASKPASS（防挂守卫，见下）、DEEPGIT_*（引擎自身）。
/// **空串一律视为未设置**：GIT_CONFIG_GLOBAL="" 会关掉全局配置、GIT_ALLOW_PROTOCOL=""
/// 会禁掉所有协议，把空串递下去就是在替用户改 git 行为（也是测试收尾 setVariable(k, "")
/// 能当「还原」用的前提——否则一条用例泄漏的空值会让后面所有用例提交时没有身份）。
let PASSTHROUGH_ENV_KEYS: Array<String> = [
    "PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "SHELL", "LANG", "LC_ALL", "TERM",
    "XDG_CONFIG_HOME", "XDG_DATA_HOME", "SSH_AUTH_SOCK",
    "http_proxy", "https_proxy", "no_proxy", "all_proxy", "ftp_proxy",
    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY", "FTP_PROXY",
    "GIT_SSH", "GIT_PROXY_COMMAND", "GIT_ALLOW_PROTOCOL", "GIT_PROTOCOL_FROM_USER",
    "GIT_CEILING_DIRECTORIES", "GIT_DISCOVERY_ACROSS_FILESYSTEM",
    "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM",
    "GIT_SSL_CAINFO", "GIT_SSL_CAPATH", "SSL_CERT_FILE", "SSL_CERT_DIR", "GNUPGHOME",
    "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "OCR_HOME"]

/// 环境变量存在且不是空白。
public func envNonEmpty(key: String): Bool {
    match (getVariable(key)) {
        case Some(v) => return !v.trimAscii().isEmpty()
        case None => return false
    }
}

/// 执行命令（同步，带真实超时）。
///
/// 设计：
/// - 管道读取放在 spawned 线程（读到 EOF），否则大输出写满管道缓冲会卡死子进程
/// - **先等管道读到 EOF，再 wait() 拿退出码** —— 顺序是承重的，见下方实测记录
/// - 环境守卫掐掉最常见的挂起源：git 凭证交互提示与 ssh 交互提示
///   （超时的直接子进程会被 terminate(force)，见下方 timedOut 分支；泄不了的只剩持有管道写端的
///   孙进程——ssh / gpg-agent 之类；有守卫后实际挂死概率极低）
/// - **timeoutMs 是整次调用的等待预算**，不是每个阶段各给一份 —— 见下方实测记录
///
/// ⚠️ 为什么必须 drain-first（实测：/bin/cat 读 400000 字节文件，重复 3 次）
///     旧顺序（wait → get）：  got = 360448 / 376832 / 376832
///     新顺序（get  → wait）：  got = 400000 / 400000 / 400000
/// wait() 返回时 SubProcess 句柄被回收，它持有的 stdout 读端随之失效，
/// 读取线程只拿得到内核管道缓冲里已经到达的那部分，剩下的直接丢失 ——
/// 而且退出码仍是 0，调用方完全看不出数据被截断。
/// 真实后果（实测 20001 个文件的仓库）：
///     git ls-files -z  真实 20001 条 / 328870 字节
///     引擎拿到        16899 条 / 278528 字节（每次丢的量都不同）
/// 于是 README 托管区里写下「16834 个跟踪文件」—— 既不是真实总数，也不是
/// 20000 的采集上限，是一个纯属虚构的数字。同一条路径影响 git log / status /
/// diff --numstat / shortlog：所有超过 ~64KB 的 git 输出都在被静默砍掉。
///
/// ⚠️ 为什么 timeoutMs 必须是**共享 deadline**（实测记录）：
/// 原来两个 `get()` 各自传了完整的 timeoutMs，等于把同一份预算花两遍：
///     outFuture.get(timeoutMs) + errFuture.get(timeoutMs)   ← 2 × 120s
/// 再加上超时后为了取回残缺输出而额外等的两段 2000ms。
/// `gitRun` 传 120000，于是最坏耗时 **244 秒**，而调用方以为上限是 120 秒。
/// execCapture 是全仓唯一的进程执行入口，一个被误报的 2 倍上界会一路放大：
/// `allProjectStatuses` 用 120s 上界等 `f.get()`，而里面每个项目都在跑 gitRun。
/// 现在整次调用共用一个绝对 deadline，真实上界是 `timeoutMs + KILL_GRACE_MS`。
public func execCapture(
    cmd: String,
    args: Array<String>,
    cwd: Option<String>,
    timeoutMs: Int64,
): ExecResult {
    var workDir: Option<Path> = None
    match (cwd) {
        case Some(c) => workDir = Some(Path(c))
        case None => ()
    }
    // 继承当前环境（否则丢失 PATH/HOME 等），再叠加防挂守卫。
    // std.env 没有枚举全部变量的 API，逐个拷贝已知关键项；
    // git 需要的就是 PATH/HOME/USER 这类基础变量。
    //
    // ⚠️ M21：代理变量（http_proxy / https_proxy / no_proxy，含大写形态）必须
    // 一起传下去。原先漏了它们 ⇒ 公司内网/代理环境下的 pull/fetch/push 连不上
    // 远端，而报出来的只有 git 自己的 "Permission denied"（真实原因是代理没生效），
    // 排查方向被完全引错。
    let guardEnv = HashMap<String, String>()
    // ⚠️ OCR_HOME：捆绑的 OpenCodeReview sidecar（dendro delegate）用它定位自己的
    // 配置/会话目录（默认 ~/.opencodereview）。Canopy 打包态会显式指向应用数据目录；
    // 不透传的话 sidecar 会去读用户家目录里另一份 OCR 的状态——review spec 的规则
    // 来源就与调用方以为的不是同一份。
    // 空串 = 没设（与 DEEPGIT_HOME / GIT_SSH_COMMAND 同一约定）。这不只是风格：
    for (key in PASSTHROUGH_ENV_KEYS) {
        // GIT_CONFIG_GLOBAL="" 在 git 眼里是「关闭全局配置」，GIT_ALLOW_PROTOCOL=""
        // 是「一个协议都不许」——把一个清空用的空串原样递下去，等于悄悄改了 git 的行为。
        match (getVariable(key)) {
            case Some(v) => if (!v.isEmpty()) { guardEnv[key] = v }
            case None => ()
        }
    }
    // GIT_CONFIG_COUNT / GIT_CONFIG_KEY_n / GIT_CONFIG_VALUE_n 是一组带下标的
    // 配置注入变量（CI、客户端启动器常用），下标个数不固定，单独按 count 枚举。
    // 上限 64：超过它的不是人写的配置，是坏掉的脚本。
    match (getVariable("GIT_CONFIG_COUNT")) {
        case Some(c) =>
            try {
                let n = Int64.parse(c.trimAscii())
                if (n > 0) {
                    let upper = if (n < 64) { n } else { 64 }
                    guardEnv["GIT_CONFIG_COUNT"] = "${upper}"
                    var i: Int64 = 0
                    while (i < upper) {
                        let k = "GIT_CONFIG_KEY_${i}"
                        let v = "GIT_CONFIG_VALUE_${i}"
                        match (getVariable(k)) {
                            case Some(kv) => guardEnv[k] = kv
                            case None => ()
                        }
                        match (getVariable(v)) {
                            case Some(vv) => guardEnv[v] = vv
                            case None => ()
                        }
                        i += 1
                    }
                }
            } catch (e: Exception) {
                ()
            }
        case None => ()
    }
    guardEnv["GIT_TERMINAL_PROMPT"] = "0"
    guardEnv["GIT_ASKPASS"] = "/bin/true"
    // ⚠️ M21：GIT_SSH_COMMAND **不再无条件覆盖**。用户 export 的自定义配置
    // （跳板机 ProxyJump、非 22 端口的 Host 别名、指定 IdentityFile）是既有事实，
    // 覆盖它 ⇒ 内网/自定义密钥环境下的 pull/fetch/push 必败，而错误只有一句
    // git 的 Permission denied。原本的用意（BatchMode 防挂）仍然保留 ——
    // 只是改成「用户没设时才兜底」。
    //
    // 与 GIT_TERMINAL_PROMPT / GIT_ASKPASS 的区别：那两个是**防挂守卫**
    // （不让 git 弹凭据框把 GUI 客户端的交互卡死），没有用户既有配置要保护。
    match (getVariable("GIT_SSH_COMMAND")) {
        case Some(userCmd) =>
            if (!userCmd.trimAscii().isEmpty()) {
                guardEnv["GIT_SSH_COMMAND"] = userCmd
            } else {
                guardEnv["GIT_SSH_COMMAND"] = DEFAULT_SSH_COMMAND
            }
        case None => guardEnv["GIT_SSH_COMMAND"] = DEFAULT_SSH_COMMAND
    }

    let sub: SubProcess
    try {
        sub = launch(
            cmd, args,
            workingDirectory: workDir,
            environment: Some(guardEnv),
            // L12：原来是 Inherit —— 子进程与父进程共享同一个 stdin。
            // MCP 模式下 stdin 是 JSON-RPC 流，任何读 stdin 的子进程
            // （自定义 credential helper 之类）会**抢食 RPC 输入**，
            // 表现为协议消息莫名丢失。改 Null 的成本是零。
            stdIn: ProcessRedirect.Discard,
            stdOut: ProcessRedirect.Pipe,
            stdErr: ProcessRedirect.Pipe,
        )
    } catch (e: Exception) {
        return ExecResult(-1, "", e.message, false)
    }

    // 取引到局部变量再交给读取线程：闭包里直接写 sub.stdOutPipe 会让读取线程
    // 去访问一个正被主线程 wait() 操作的句柄。
    let outStream = sub.stdOutPipe
    let errStream = sub.stdErrPipe
    let outFuture = spawn {
        return readAllFromPipe(outStream)
    }
    let errFuture = spawn {
        return readAllFromPipe(errStream)
    }

    // 第一步：等两个管道都读到 EOF。子进程退出 → 写端关闭 → EOF。
    //
    // ⚠️ 两个 get() 必须共用**同一个绝对 deadline**，各自再拿一份 timeoutMs
    // 等于把预算花两遍（详见本函数文档的实测记录）。这里算一次 endAt，
    // 之后每一步都只取「剩下的」。
    let endAt = nowMillis() + timeoutMs
    // 至少给 1ms：get(0) 会在任何情况下立刻抛，读线程连启动的机会都没有。
    func left(): Duration {
        let remain = endAt - nowMillis()
        return Duration.millisecond * (if (remain > 0) { remain } else { 1 })
    }
    var outRead = ("", true)
    var errRead = ("", true)
    var timedOut = false
    try {
        outRead = outFuture.get(left())
    } catch (e: TimeoutException) {
        timedOut = true
    }
    if (!timedOut) {
        try {
            errRead = errFuture.get(left())
        } catch (e: TimeoutException) {
            timedOut = true
        }
    }
    // 管道读取也必须有上界：子进程若派生了存活更久的孙进程（git lfs、gpg pinentry、
    // 自定义 credential.helper，或仓库里 core.sshCommand 覆盖了本函数设的
    // GIT_SSH_COMMAND），孙进程会继承 stdout/stderr 的写端 → 永远不 EOF。
    // execCapture 是全仓唯一的进程执行入口，一旦挂死就是整条命令挂死，
    // 而且每次泄漏两个读取线程（长驻 serve/mcp 下会累积）。
    if (timedOut) {
        Log.warn(pickText("Subprocess timed out or pipe never closed; terminating: ${cmd} ${joinStrings(args, " ")} (${timeoutMs}ms)",
            "子进程超时或管道未关闭，终止：${cmd} ${joinStrings(args, " ")}（${timeoutMs}ms）"))
        // 必须杀掉再返回。放任不管会留下孤儿进程，而 runGitOp 的 commit 路径会先跑
        // `git add -A` —— 超时的 git add 会留下 .git/index.lock，之后用户仓库里
        // 所有 git 操作都报 "Unable to create index.lock: File exists"。
        // 杀掉后管道才会 EOF，上面两个 spawn 读取线程才能退出，避免线程泄漏累积。
        //
        // ⚠️ 已知残留：terminate(force) 只作用于**直接子进程**。若被杀的 git
        // 已经派生了 ssh / gpg-agent 之类持有管道写端的孙进程，它们会继续活着
        // （= 孤儿）。仓颉 1.0.5 的 std.process 不暴露进程组 / setsid，
        // 没有可靠的修法，所以这里只如实记录现状，不假装解决。
        killSubprocess(sub)
        // 尽力把已经读到的数据取回来（此时读端会正常 EOF），别把等待白白丢掉。
        // 注意：这里拿到的是**残缺**数据，所以下面一律按失败返回，不当成有效输出。
        //
        // 这段是整次调用里唯一在 timeoutMs **之外**的等待。
        // 两个 get 也共用一个 grace deadline（不是各给一份 KILL_GRACE_MS）——
        // 否则又是一处「同一份预算花两遍」，只是换了个地方。
        let graceEnd = nowMillis() + KILL_GRACE_MS
        func graceLeft(): Duration {
            let remain = graceEnd - nowMillis()
            return Duration.millisecond * (if (remain > 0) { remain } else { 1 })
        }
        try {
            outRead = outFuture.get(graceLeft())
        } catch (e: Exception) {
            ()
        }
        try {
            errRead = errFuture.get(graceLeft())
        } catch (e: Exception) {
            ()
        }
        return ExecResult(-1, "", if (errRead[0].isEmpty()) { pickText(
            "command timed out or pipe not closed (${timeoutMs}ms): ${cmd}",
            "命令超时或管道未关闭（${timeoutMs}ms）：${cmd}") } else { errRead[0] }, true)
    }

    // 第二步：管道都 EOF 了，子进程几乎必然已退出，wait 是瞬时的。
    // 上界也必须从同一份预算里出，不能再额外给 5000ms。
    var code: Int64 = 0
    try {
        code = sub.wait(timeout: Some(left()))
    } catch (e: TimeoutException) {
        killSubprocess(sub)
        return ExecResult(-1, outRead[0], errRead[0], true)
    } catch (e: Exception) {
        code = -1
        killSubprocess(sub)
    }

    // 读取过程中真的抛过错（管道被关闭、fd 失效等）→ 拿到的数据是残缺的。
    // 这种情况必须报错而不是返回半截输出 + exit 0：调用方无法区分
    // 「命令成功但输出短」和「命令成功但输出被砍了一半」。
    if (!outRead[1] || !errRead[1]) {
        let note = pickText("error reading subprocess output via pipe; captured data is incomplete",
            "读取子进程输出时管道出错，返回的数据不完整")
        return ExecResult(-1, outRead[0], joinNote(errRead[0], note), false)
    }
    return ExecResult(code, outRead[0], errRead[0], false)
}

/// 拼一条带后缀的 stderr；空则只返回后缀。
private func joinNote(text: String, note: String): String {
    if (text.isEmpty()) {
        return note
    }
    return text + "\n" + note
}

/// 终止子进程。进程可能已自行退出，此时 terminate 会抛错 —— 吞掉即可，
/// 无论是否杀成功调用方都不该因此崩。
private func killSubprocess(sub: SubProcess): Unit {
    try {
        if (sub.isAlive()) {
            sub.terminate(force: true)
        }
    } catch (e: Exception) {
        ()
    }
}

/// 读管道到 EOF，UTF-8 容错解码。返回 (文本, 是否完整读完)。
///
/// ⚠️ 第二个返回值是承重的。以前这里 `catch (e: Exception) { () }` 把读错误吞掉，
/// 直接返回已读到的半截数据 —— 配合 wait-first 的顺序缺陷，管道被关闭时
/// 读错误发生、数据被静默截断，而退出码仍是 0，调用方无从察觉。
/// 现在读出错就如实上报，由 execCapture 变成一次失败而不是一份残缺的成功结果。
func readAllFromPipe(pipe: ?InputStream): (String, Bool) {
    match (pipe) {
        case Some(input) =>
            // 逐块收取（审查 L15：原实现把每个字节 add 进 ArrayList——
            // 64KB 缓冲逐次 add，每字节带扩容检查）。块内拷贝进预分配
            // 数组，最后拼一次大数组再解码。
            let chunks = ArrayList<Array<UInt8>>()
            var total: Int64 = 0
            let buf = Array<UInt8>(65536, repeat: 0u8)
            var clean = true
            while (true) {
                var n = 0
                try {
                    n = input.read(buf)
                } catch (e: Exception) {
                    clean = false
                    break
                }
                if (n <= 0) {
                    break
                }
                var piece: Array<UInt8> = Array<UInt8>(n, repeat: 0u8)
                for (i in 0..n) {
                    piece[i] = buf[i]
                }
                chunks.add(piece)
                total += n
            }
            var all: Array<UInt8> = Array<UInt8>(total, repeat: 0u8)
            var off: Int64 = 0
            for (c in chunks) {
                for (i in 0..c.size) {
                    all[off + i] = c[i]
                }
                off += c.size
            }
            return (fromUtf8Lossy(all), clean)
        case None => return ("", true)
    }
}

/// 执行命令并返回 (exitCode, stdout, stderr)
public func execOut(
    cmd: String,
    args: Array<String>,
    cwd: Option<String>,
): (Int64, String, String) {
    let r = execCapture(cmd, args, cwd, 60000)
    return (r.exitCode, r.stdout, r.stderr)
}

/// 执行 git；失败时抛 DgError（可用 tolerate 容忍失败）
///
/// ⚠️ tolerate 的语义是「**失败就返回空串，不报错**」——它不是 mustSucceed。
/// 全仓曾有 288 处测试用 `gitRun(dir, args, true)`，看上去像「这条必须成功」，
/// 实际是「这条失败也别吭声」。代价是测试可以在前提不成立时**空转绿**。
///
/// 本轮真实踩中的例子：两个新测试要建裸库当 remote，写的是
///     gitRun(remote, ["init", "-q", "--bare"], true)
/// 而 remote 目录根本不存在 —— `git -C <不存在的目录>` 直接失败，
/// 裸库没建起来，后面的 `git push -u origin feature-x` 也一起失败。
/// 于是「分支比自己的 upstream 新 1 个提交」这个前提从未成立，
/// 而被测代码恰好在这个前提下**也是对的**，测试绿了，却什么也没测到。
///
/// 判据：**测试里凡是后续断言依赖其结果的 git 步骤，一律传 false。**
/// 只有「失败也在预期内」的探测性命令（如 `git stash list` 探有无 stash）
/// 才传 true。全仓测试区的 gitRun 已统一改为 false。

/// git 超时预算（毫秒）：gitRun / gitTry / gitRaw 三个入口共用，
/// kernel/git.cj 的「120 秒」错误文案也从此派生——全仓 git 超时只有一个事实来源。
///
/// ⚠️ 跨包契约：kernel/git.cj 的错误文案**从此常量派生**，
/// 不许在文案里再写裸字面量——同一事实两份拷贝，改一处漏一处，
/// 用户看到的超时上限就成了谎言（实际 120s 文案说 60s，或反过来）。
/// kernel 侧按 `GIT_TRY_TIMEOUT_MS / 1000` 换算秒数。
public let GIT_TRY_TIMEOUT_MS: Int64 = 120000

public func gitRun(
    repoDir: String,
    args: Array<String>,
    tolerate: Bool,
): String {
    let fullArgs = ArrayList<String>()
    fullArgs.add("-c")
    fullArgs.add("core.quotepath=false")
    fullArgs.add("-c")
    fullArgs.add("color.ui=false")
    fullArgs.add("-C")
    fullArgs.add(repoDir)
    for (a in args) {
        fullArgs.add(a)
    }
    let r = execCapture("git", fullArgs.toArray(), None, GIT_TRY_TIMEOUT_MS)
    if (r.exitCode != 0) {
        if (tolerate) {
            return ""
        }
        // join 提到局部变量：插值 `${}` 里不能写带转义引号的表达式
        let argStr = joinStrings(args, " ")
        throw DgError(
            "GIT_FAILED",
            pickText("git ${argStr} failed (cwd=${repoDir})",
                "git ${argStr} 失败（cwd=${repoDir}）"),
            1,
            Some(r.stderr.trimAscii()),
        )
    }
    return r.stdout.trimAscii()
}

/// 执行 git，不抛异常，返回结构体
public func gitTry(repoDir: String, args: Array<String>): ExecResult {
    let fullArgs = ArrayList<String>()
    fullArgs.add("-c")
    fullArgs.add("core.quotepath=false")
    fullArgs.add("-c")
    fullArgs.add("color.ui=false")
    fullArgs.add("-C")
    fullArgs.add(repoDir)
    for (a in args) {
        fullArgs.add(a)
    }
    return execCapture("git", fullArgs.toArray(), None, GIT_TRY_TIMEOUT_MS)
}

/// 执行 git，不抛异常，返回结构体——超时预算由调用方指定。
///
/// 只有确实需要与 GIT_TRY_TIMEOUT_MS 不同预算的调用点才用它（如面板级的
/// pull / push / fetch 走 GIT_OP_NETWORK_TIMEOUT_MS）；其余一律走 gitTry，
/// 让「全仓 git 超时只有一个事实来源」这句话继续成立。
public func gitTryTimeout(repoDir: String, args: Array<String>, timeoutMs: Int64): ExecResult {
    let fullArgs = ArrayList<String>()
    fullArgs.add("-c")
    fullArgs.add("core.quotepath=false")
    fullArgs.add("-c")
    fullArgs.add("color.ui=false")
    fullArgs.add("-C")
    fullArgs.add(repoDir)
    for (a in args) {
        fullArgs.add(a)
    }
    return execCapture("git", fullArgs.toArray(), None, timeoutMs)
}

/// 执行 git，保留原始输出（不 trim，用于 -z 输出）
public func gitRaw(repoDir: String, args: Array<String>): String {
    let fullArgs = ArrayList<String>()
    fullArgs.add("-c")
    fullArgs.add("core.quotepath=false")
    fullArgs.add("-c")
    fullArgs.add("color.ui=false")
    fullArgs.add("-C")
    fullArgs.add(repoDir)
    for (a in args) {
        fullArgs.add(a)
    }
    let r = execCapture("git", fullArgs.toArray(), None, GIT_TRY_TIMEOUT_MS)
    if (r.exitCode != 0) {
        throw DgError("GIT_FAILED", pickText("git call failed", "git 调用失败"), 1, Some(r.stderr.trimAscii()))
    }
    return r.stdout
}

/// 命令是否存在
public func commandExists(cmd: String): Bool {
    let r = execCapture("which", [cmd], None, 8000)
    return r.exitCode == 0 && !r.stdout.isBlank()
}

// ------------------------------ 测试 ------------------------------

@Test
func testExecCaptureEcho(): Unit {
    let r = execCapture("echo", ["hello"], None, 8000)
    @Assert(r.exitCode == 0)
    @Assert(r.stdout.trimAscii() == "hello")
}

@Test
func testExecCaptureFailure(): Unit {
    let r = execCapture("/nonexistent-binary-xyz", [], None, 5000)
    @Assert(!r.ok())
}

@Test
func testExecCaptureTerminatesTimedOutProcess(): Unit {
    // 超时必须真的把子进程杀掉，不能只是「放弃等待」。
    // 放任不管会留下孤儿进程；而 runGitOp 的 commit 路径会先跑 `git add -A`，
    // 超时的 git add 会留下 .git/index.lock，之后用户仓库里所有 git 操作
    // 都会报 "Unable to create index.lock: File exists"。
    // 另外读取 stdout/stderr 的两个 spawn 线程也要靠进程被杀后拿到 EOF 才能退出。
    let marker = "deepgit-timeout-probe"
    let r = execCapture(shellWithExecA(), ["-c", "exec -a ${marker} sleep 30"], None, 700)
    @Assert(r.timedOut)
    @Assert(r.exitCode == -1)
    @Assert(r.stderr.contains("超时"))

    // 给操作系统一点回收时间（复用自身提供的 execCapture，不引入额外依赖）
    _ = execCapture("/bin/sleep", ["0.4"], None, 5000)
    let ps = execCapture("/bin/ps", ["-Ao", "comm"], None, 5000)
    // 探针进程必须已经不在了
    @Assert(!ps.stdout.contains(marker))
}

@Test
func testExecCaptureTimeoutIsATotalBoundNotPerPhase(): Unit {
    // timeoutMs 必须是**整次调用**的等待预算，而不是每个阶段各给一份。
    //
    // 原实现有两处「同一份预算花两遍」：
    //   ① 超时后取回残缺输出时，两个 get 各等 2000ms（合计 4000ms）
    //   ② 管道阶段两个 get 各拿一份完整的 timeoutMs
    //
    // ⚠️⚠️ 这条测试**拿不出能红的负控** —— 两处在本机都不可观测，如实记录：
    //
    //   ① kill 掉子进程之后管道立刻 EOF，两个 grace get 瞬间返回，
    //     4000ms 根本花不出去。（试过把 grace 退回「各一份」，测试照样全绿。）
    //   ② 需要「stdout 已 EOF 但 stderr 被某个孙进程持有」才会真的花两倍。
    //     仓颉 launch 出来的管道 fd 带 CLOEXEC，后台进程 exec 后就丢掉写端，
    //     构造不出来（实测记录见
    //     testExecCaptureIsBoundedWhenCommandIgnoresTermination）。
    //     试过 `sh -c 'sleep 5 & exit'` 之类，stdout 同样被后台进程持有，
    //     第一个 get 直接超时，第二个压根不会执行。
    //
    // 所以这两处是**按代码读出来的**修复，不是测出来的。
    // 留这条测试的价值是：它锁住「总耗时 ≤ timeoutMs + KILL_GRACE_MS + 余量」
    // 这个不变量。哪天换平台 / 换 launch 实现让上述场景变得可达（最可能是
    // CLOEXEC 被去掉），它会立刻变红。不变量的正确性由构造保证，不由本次验证保证。
    let timeoutMs: Int64 = 1500
    let t0 = DateTime.now().toUnixTimeStamp().toMilliseconds()
    let r = execCapture(shellWithExecA(), ["-c", "exec -a dg-totalbound-probe sleep 30"], None, timeoutMs)
    let elapsed = DateTime.now().toUnixTimeStamp().toMilliseconds() - t0
    @Assert(r.timedOut)
    @Assert(!r.ok())
    let bound = timeoutMs + KILL_GRACE_MS + 1000
    @Assert(elapsed < bound)
    // 这条是**有**判别力的：进程必须真被杀掉，否则只是一次「放弃等待」，
    // 而放弃等待会留下 .git/index.lock 把用户仓库里的 git 全锁死。
    _ = execCapture("/bin/sleep", ["0.3"], None, 5000)
    let ps = execCapture("/bin/ps", ["-Ao", "comm"], None, 5000)
    @Assert(!ps.stdout.contains("dg-totalbound-probe"))
}

@Test
func testGitRunVersion(): Unit {
    let out = gitRun("/tmp", ["--version"], false)
    @Assert(out.contains("git version"))
}

@Test
func testGitTryToleratesFailure(): Unit {
    let r = gitTry("/tmp", ["rev-parse", "--verify", "nonexistent-ref-xyz"])
    @Assert(!r.ok())
}

@Test
func testCommandExists(): Unit {
    @Assert(commandExists("git"))
    @Assert(!commandExists("definitely-not-a-real-binary-xyz"))
}

// ------------------------------ 测试 ------------------------------

@Test
func testExecCaptureBasic(): Unit {
    let r = execCapture("echo", ["hello"], None, 5000)
    @Assert(r.ok())
    @Assert(r.stdout.contains("hello"))
    @Assert(!r.timedOut)
}

@Test
func testExecCaptureTimeoutActuallyTimesOut(): Unit {
    // 挂死命令：必须在超时附近返回 timedOut，而不是永远阻塞
    let t0 = DateTime.now().toUnixTimeStamp().toMilliseconds()
    let r = execCapture("sleep", ["30"], None, 500)
    let elapsed = DateTime.now().toUnixTimeStamp().toMilliseconds() - t0
    @Assert(r.timedOut)
    @Assert(!r.ok())
    @Assert(elapsed < 5000)  // 远小于 sleep 30s
}

@Test
func testExecCaptureLargeOutput(): Unit {
    // 大输出（>64KB 管道缓冲）：并发读取线程必须让它正常走完而不是死锁
    let r = execCapture("sh", ["-c", "i=0; while [ $i -lt 8000 ]; do echo line_$i; i=$((i+1)); done"], None, 30000)
    @Assert(r.ok())
    @Assert(!r.timedOut)
    @Assert(r.stdout.size > 60000)
}

@Test
func testExecCaptureIsBoundedWhenCommandIgnoresTermination(): Unit {
    // execCapture 是全仓唯一的进程执行入口，一旦挂死就是整条命令挂死，
    // 所以「无论子进程多顽固，都必须在 timeoutMs + 余量内返回」是不变量。
    // 这里用忽略 SIGTERM 的命令验证：killSubprocess 的 force 终止必须真的生效，
    // 否则一个不配合的进程就能把 update / status / doctor 全部拖死。
    let t0 = DateTime.now().toUnixTimeStamp().toMilliseconds()
    let r = execCapture("/bin/sh", ["-c", "trap '' TERM; /bin/sleep 30"], None, 700)
    let elapsed = DateTime.now().toUnixTimeStamp().toMilliseconds() - t0
    @Assert(r.timedOut)
    @Assert(elapsed < 10000)  // 远小于 sleep 30s，也小于 force kill 可能失败时的 30s
    @Assert(r.stderr.contains("超时"))

    // 顺带锁定「管道读取也有上界」这条修复。
    // ⚠️ 实测记录：审计提出的「孙进程继承管道写端 → EOF 永不到」场景在本机**不可复现** ——
    // 仓颉 launch 出来的管道 fd 带 CLOEXEC，后台进程 exec 后就丢掉了写端
    // （诊断：sh -c '/bin/sleep 3 & echo done' 在 execCapture 里 4ms 就 EOF，
    //   同样的命令用 Python 的 Popen 则 3s 后仍未 EOF）。
    // 所以下面的 get() 上界是防御性的：它保证「主进程已退出但管道没关」时仍有返回点，
    // 代价为零，且在换平台 / 换 launch 实现时能兜住。
}



/// 大输出必须完整取回，一条字节都不能少。
///
/// 旧实现是 `sub.wait()` → `outFuture.get()`：wait 返回时 SubProcess 句柄被回收，
/// 读端随之失效，读取线程只拿得到内核管道缓冲里已到达的部分，退出码却是 0。
/// 实测 /bin/cat 读 400000 字节，重复三次分别只拿到 360448 / 376832 / 376832。
/// 这不是上限，是竞态 —— 换台机器、换个负载就可能全丢。
@Test
func testExecCaptureDoesNotTruncateLargeOutput(): Unit {
    // 远超管道缓冲（64KB），且远大于任何一次 read() 的返回量
    let want = 400000
    let r = execCapture("/bin/sh", ["-c", "head -c ${want} /dev/zero | tr '\\0' 'a'"], None, 30000)
    @Assert(r.ok())
    @Assert(!r.timedOut)
    @Assert(r.stdout.size == want)
}

/// 直接从文件读也要完整 —— 走的是同一条管道路径，不能因为来源不同就丢数据。
@Test
func testExecCaptureDoesNotTruncateWhenReadingFile(): Unit {
    let path = "/tmp/deepgit-bigout-${nowMillis()}.bin"
    let want = 400000
    let unit = Array<UInt8>(4000, repeat: UInt8(97))
    let all = ArrayList<UInt8>()
    for (i in 0..100) {
        for (b in unit) {
            all.add(b)
        }
    }
    File.writeTo(Path(path), all.toArray())
    let r = execCapture("/bin/cat", [path], None, 30000)
    @Assert(r.ok())
    @Assert(r.stdout.size == want)
    removePathIfExists(path)
}

/// 同一路径重复执行必须稳定拿到同样的长度 —— 竞态的特征就是「有时对有时不对」。
@Test
func testExecCaptureLargeOutputIsStableAcrossRuns(): Unit {
    for (i in 0..5) {
        let r = execCapture("/bin/sh", ["-c", "head -c 400000 /dev/zero | tr '\\0' 'b'"], None, 30000)
        @Assert(r.ok())
        @Assert(r.stdout.size == 400000)
    }
}

@Test
func testGitRunTolerateSilentlySwallowsFailure(): Unit {
    // 锁定 gitRun 最容易被误用的那个语义。
    //
    // tolerate 的意思是「失败返回空串」，**不是**「必须成功」。
    // 测试里写 `gitRun(dir, args, true)` 看起来像断言，实际什么都没断言：
    // 目录不存在、参数写错、ref 不存在 —— 全部静默通过，
    // 后续断言在一个从未成立的前提上运行，于是空转绿。
    //
    // 本轮两个新测试就是这么假绿的（裸库没建成 → push 失败 → upstream 差恒为 0
    // → 被测代码「恰好也对」→ 测试绿）。所以这条测试必须存在：
    // 它让 tolerate 的危险语义在任何改动下都留在纸面上。
    let missing = "/tmp/deepgit-no-such-dir-${nowMillis()}"

    // tolerate=true：不抛，返回空串 —— 静默吞掉
    let out = gitRun(missing, ["init"], true)
    @Assert(out.isEmpty())

    // tolerate=false：必须抛，且错误要指名道姓
    var threw = false
    try {
        _ = gitRun(missing, ["init"], false)
    } catch (e: DgError) {
        threw = true
        @Assert(e.code == "GIT_FAILED")
        @Assert(e.msgText.contains("init"))
        // stderr 必须带出来，否则「为什么失败」就丢了
        match (e.details) {
            case Some(d) => @Assert(!d.isEmpty())
            case None => @Assert(false)
        }
    }
    @Assert(threw)

    // 正常路径不受影响
    let base = "/tmp/deepgit-execok-${nowMillis()}"
    ensureDir(base)
    @Assert(gitRun(base, ["init", "-q"], false).isEmpty())   // init 无输出但不失败
    @Assert(gitRun(base, ["rev-parse", "--is-inside-work-tree"], false) == "true")
    removePathIfExists(base)
}

/// M21 回归：代理变量必须传给子进程。原先白名单漏了 http_proxy 一族 ⇒
/// 内网/代理环境下的 git pull/push 连不上远端，而报出来的只有一句 git 的
/// "Permission denied"，排查方向被整个引错。
@Test
func testExecCapturePassesProxyVariablesThrough(): Unit {
    // M21 复审：环境变量是进程级全局——还原必须绑 finally，否则断言一挂，
    // 假代理会泄漏给同一测试进程内的后续所有用例（不变量 36 同源）。
    setVariable("all_proxy", "socks5://127.0.0.1:8899")
    setVariable("NO_PROXY", "internal.example")
    try {
        let r = execCapture("/usr/bin/env", [], None, 10000)
        @Assert(r.exitCode == 0)
        @Assert(r.stdout.contains("socks5://127.0.0.1:8899"))
        @Assert(r.stdout.contains("internal.example"))
    } finally {
        setVariable("all_proxy", "")
        setVariable("NO_PROXY", "")
    }
}

/// M21 回归：用户自己 export 的 GIT_SSH_COMMAND 必须原样传下去。
/// 原来无条件覆盖成 BatchMode 默认值 ⇒ 跳板机/非标准端口/指定密钥环境下
/// pull/fetch/push 必败。
@Test
func testExecCaptureDoesNotOverrideUserSshCommand(): Unit {
    setVariable("GIT_SSH_COMMAND", "ssh -oProxyJump=bastion -p 2222")
    try {
        let r = execCapture("/usr/bin/env", [], None, 10000)
        @Assert(r.exitCode == 0)
        @Assert(r.stdout.contains("ProxyJump=bastion"))
    } finally {
        setVariable("GIT_SSH_COMMAND", "")
    }

    // 用户没设 ⇒ 兜底的 BatchMode 守卫仍然生效（防挂的那一半不许丢）
    let r2 = execCapture("/usr/bin/env", [], None, 10000)
    @Assert(r2.stdout.contains("BatchMode=yes"))
}

/// 透传白名单回归：收紧类（协议限制）、信任类（CA / 签名 / 配置间接层）、身份类
/// 都必须原样到达子进程。漏掉 GIT_ALLOW_PROTOCOL 的后果不是「不方便」，
/// 是引擎替用户拆掉了自己设的安全限制。
@Test
func testExecCapturePassesGitHardeningVariablesThrough(): Unit {
    setVariable("GIT_ALLOW_PROTOCOL", "ssh,https")
    setVariable("GIT_CONFIG_NOSYSTEM", "1")
    setVariable("GIT_CONFIG_COUNT", "1")
    setVariable("GIT_CONFIG_KEY_0", "commit.gpgsign")
    setVariable("GIT_CONFIG_VALUE_0", "false")
    setVariable("SSL_CERT_FILE", "/tmp/canopy-test-ca.pem")
    setVariable("GNUPGHOME", "/tmp/canopy-test-gnupg")
    setVariable("GIT_AUTHOR_NAME", "ci-author")
    try {
        let r = execCapture("/usr/bin/env", [], None, 10000)
        @Assert(r.exitCode == 0)
        @Assert(r.stdout.contains("GIT_ALLOW_PROTOCOL=ssh,https"))
        @Assert(r.stdout.contains("GIT_CONFIG_NOSYSTEM=1"))
        @Assert(r.stdout.contains("GIT_CONFIG_COUNT=1"))
        @Assert(r.stdout.contains("GIT_CONFIG_KEY_0=commit.gpgsign"))
        @Assert(r.stdout.contains("GIT_CONFIG_VALUE_0=false"))
        @Assert(r.stdout.contains("SSL_CERT_FILE=/tmp/canopy-test-ca.pem"))
        @Assert(r.stdout.contains("GNUPGHOME=/tmp/canopy-test-gnupg"))
        @Assert(r.stdout.contains("GIT_AUTHOR_NAME=ci-author"))
    } finally {
        for (k in ["GIT_ALLOW_PROTOCOL", "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0",
            "GIT_CONFIG_VALUE_0", "SSL_CERT_FILE", "GNUPGHOME", "GIT_AUTHOR_NAME"]) {
            setVariable(k, "")
        }
    }
}

/// 没设的 GIT_CONFIG_COUNT 不能凭空造出一份空配置；非法的 count 也不能让调用崩。
@Test
func testExecCaptureIgnoresAbsentOrBrokenGitConfigCount(): Unit {
    setVariable("GIT_CONFIG_COUNT", "not-a-number")
    try {
        let r = execCapture("/usr/bin/env", [], None, 10000)
        @Assert(r.exitCode == 0)
        @Assert(!r.stdout.contains("GIT_CONFIG_COUNT"))
    } finally {
        setVariable("GIT_CONFIG_COUNT", "")
    }
}

/// gitTryTimeout 的预算是调用方给的：够短就能把一条慢命令判成超时（timedOut + 退出码 -1）。
@Test
func testGitTryTimeoutIsHonored(): Unit {
    let dir = "/tmp/dg-trytimeout-${nowMillis()}"
    ensureDir(dir)
    try {
        // alias 里 `!` 开头的走 shell：sleep 3 远超 300ms 预算
        let r = gitTryTimeout(dir, ["-c", "alias.slow=!sleep 3", "slow"], 300)
        @Assert(r.timedOut)
        @Assert(r.exitCode != 0)
        // 默认预算下同一条命令是能跑完的（避免把「alias 不被识别」误当成功）
        let ok = gitTryTimeout(dir, ["-c", "alias.hello=!echo ran", "hello"], 30000)
        @Assert(ok.ok())
        @Assert(ok.stdout.contains("ran"))
    } finally {
        removePathIfExists(dir)
    }
}

@Test
func testEnvNonEmpty(): Unit {
    @Assert(!envNonEmpty("CANOPY_SURELY_UNSET_VAR"))
    setVariable("CANOPY_TEST_ENV_PROBE", "  ")
    try {
        @Assert(!envNonEmpty("CANOPY_TEST_ENV_PROBE"))
        setVariable("CANOPY_TEST_ENV_PROBE", "x")
        @Assert(envNonEmpty("CANOPY_TEST_ENV_PROBE"))
    } finally {
        setVariable("CANOPY_TEST_ENV_PROBE", "")
    }
}

/// L12 回归：子进程的 stdin 必须是 Null 而不是 Inherit。
/// MCP 模式下 stdin 是 JSON-RPC 流，读 stdin 的子进程会抢食协议输入。
@Test
func testExecCaptureChildGetsNullStdin(): Unit {
    // /bin/cat 会把 stdin 原样吐到 stdout。Inherit 模式下它会读到父进程的
    // stdin（测试里通常是终端或 /dev/null，行为不确定）；Null 模式下立刻 EOF。
    let r = execCapture("/bin/cat", [], None, 5000)
    @Assert(r.exitCode == 0)
    @Assert(r.stdout.isEmpty())
}


// MARK: - 单一事实来源与测试隔离的源码守卫（本轮清理新增）

/// 从源码里抽取以 needle 开头、首个 '{' 起的花括号配平函数体。
/// needle 由调用方拼接构造——整串写进本文件会与被扫对象自匹配。
func extractBracedBody(src: String, needle: String): Option<String> {
    let nb = needle.toArray()
    let bs = src.toArray()
    var at: Int64 = -1
    var i: Int64 = 0
    while (i + nb.size <= bs.size) {
        var ok = true
        for (j in 0..nb.size) {
            if (bs[i + j] != nb[j]) { ok = false; break }
        }
        if (ok) { at = i; break }
        i += 1
    }
    if (at < 0) { return None }
    var openAt: Int64 = -1
    var k = at + nb.size
    while (k < bs.size) {
        if (bs[k] == 123) { openAt = k; break }   // '{'
        k += 1
    }
    if (openAt < 0) { return None }
    var depth: Int64 = 0
    var m = openAt
    while (m < bs.size) {
        if (bs[m] == 123) { depth += 1 }
        else if (bs[m] == 125) {
            depth -= 1
            if (depth == 0) { return Some(src[at..m + 1]) }
        }
        m += 1
    }
    return None
}

/// 本文件源码剥注释后的纯代码（跨行状态携带；判据消费方用它防
/// 「解释性注释里的旧写法假匹配」——不变量 30）。
func execSourceCodeOnly(): Option<String> {
    let srcOpt = readFileTextChecked("src/util/exec.cj")
    match (srcOpt) {
        case Some(raw) =>
            let sb = StringBuilder()
            var st = CjStripState.Normal
            for (line in raw.split("\n")) {
                let (stripped, next) = stripCjCommentEx(line, st)
                st = next
                sb.append(stripped)
                sb.append("\n")
            }
            return Some(sb.toString())
        case None => return None
    }
}

/// gitTry 的超时必须来自具名常量 GIT_TRY_TIMEOUT_MS，体内不许再有裸 120000
/// （kernel 侧「120 秒」文案从常量派生——同一条事实的三份拷贝已收口成一份）。
@Test
func testGitTryTimeoutComesFromNamedConstant(): Unit {
    @Assert(GIT_TRY_TIMEOUT_MS == 120000)   // 钉住文档承诺的 120 秒
    let codeOpt = execSourceCodeOnly()
    @Assert(codeOpt.isSome())   // 前提：真的读到了源码
    match (codeOpt) {
        case Some(code) =>
            let bodyOpt = extractBracedBody(code, "func git" + "Try(")
            @Assert(bodyOpt.isSome())   // 前提：函数体抽得到
            match (bodyOpt) {
                case Some(body) =>
                    @Assert(body.contains("GIT_TRY_TIMEOUT_MS"))
                    let bare = "12000" + "0"
                    @Assert(!body.contains(bare))
                case None => @Assert(false)
            }
        case None => @Assert(false)
    }
}

/// finally 块起点（'{' 的下标）；找不到返回 -1。
func finallyOpenAt(body: String): Int64 {
    let bs = body.toArray()
    var i: Int64 = 0
    while (i + 7 <= bs.size) {
        if (bs[i] == 102 && bs[i + 1] == 105 && bs[i + 2] == 110 && bs[i + 3] == 97
            && bs[i + 4] == 108 && bs[i + 5] == 108 && bs[i + 6] == 121) {   // "finally"
            var k = i + 7
            while (k < bs.size && bs[k] != 123) { k += 1 }
            if (k < bs.size) { return k }
        }
        i += 1
    }
    return -1
}

/// 数 body 里 `, "")` 形态的 setVariable 空串还原调用，返回
/// (总数, 落在 finally 区间内的数量)——M21 还原绑 finally 的判据。
func restoresInsideFinally(body: String): (Int64, Int64) {
    let openAt = finallyOpenAt(body)
    if (openAt < 0) { return (0, 0) }
    let bs = body.toArray()
    var depth: Int64 = 0
    var endAt: Int64 = -1
    var m = openAt
    while (m < bs.size) {
        if (bs[m] == 123) { depth += 1 }
        else if (bs[m] == 125) {
            depth -= 1
            if (depth == 0) { endAt = m; break }
        }
        m += 1
    }
    if (endAt < 0) { return (0, 0) }
    let marker = ", \"\")"
    let mb = marker.toArray()
    var total: Int64 = 0
    var inside: Int64 = 0
    var i: Int64 = 0
    let n = bs.size
    while (i + mb.size <= n) {
        var ok = true
        for (j in 0..mb.size) {
            if (bs[i + j] != mb[j]) { ok = false; break }
        }
        if (ok) {
            total += 1
            if (i >= openAt && i <= endAt) { inside += 1 }
            i += mb.size
        } else {
            i += 1
        }
    }
    return (total, inside)
}

/// 两个 M21 测试的环境还原必须绑在 finally 里：断言中途失败时
/// 假代理/假 bastion SSH 不许泄漏给同进程的后续用例（不变量 36/37）。
/// 断言失败路径用行为测试覆盖不到（测试自己失败就终止了），只能源码断言。
@Test
func testM21EnvRestoreIsBoundToFinally(): Unit {
    let codeOpt = execSourceCodeOnly()
    @Assert(codeOpt.isSome())   // 前提：真的读到了源码
    match (codeOpt) {
        case Some(code) =>
            let names = ["PassesProxyVariablesThrough", "DoesNotOverrideUserSshCommand"]
            for (nm in names) {
                let needle = "func testExecCapture" + nm + "()"
                let bodyOpt = extractBracedBody(code, needle)
                @Assert(bodyOpt.isSome())   // 前提：函数体抽得到
                match (bodyOpt) {
                    case Some(body) =>
                        let (total, inside) = restoresInsideFinally(body)
                        @Assert(total > 0)          // 前提：判据没失灵（真有还原可数）
                        @Assert(total == inside)    // 全部还原都必须落在 finally 区间内
                    case None => @Assert(false)
                }
            }
        case None => @Assert(false)
    }
}
