// build.cj — cjpm 构建钩子：引擎构建完成后，同步构建捆绑的 OpenCodeReview sidecar。
//
// 【为什么在 post-build】Cangjie 1.0.5 没有任意资源嵌入机制，OCR 只能是原生 sidecar。
// 放在 post-build 才能保证每一次 cjpm build 都产出同一套「引擎 + OCR」发行物，而不是依赖
// 发布脚本临时补构建。--skip-script 会跳过本钩子，因此发行脚本不得使用该选项。
import std.env.*
import std.fs.*
import std.process.*

private const OCR_COMMIT = "22cfc246eec3436e19716c3f2af8a3d7a4bbbf38"
private const OCR_SHORT_COMMIT = "22cfc246"
private const OCR_VERSION = "v0.0.0-22cfc246"

private func run(cmd: String, args: Array<String>, cwd: String): Int64 {
    return execute(cmd, args, workingDirectory: Some(Path(cwd)))
}

private func copyIfPresent(src: String, dst: String): Unit {
    if (exists(Path(src))) {
        File.writeTo(Path(dst), File.readFrom(Path(src)))
    }
}

private func stagePostBuild(): Int64 {
    let root = getWorkingDirectory().toString()
    let ocrDir = root + "/third_party/open-code-review"
    if (!exists(Path(ocrDir + "/go.mod"))) {
        println("[build] OCR submodule missing: third_party/open-code-review")
        println("[build] run: git submodule update --init third_party/open-code-review")
        return 1
    }

    var exe = ""
    match (getVariable("OS")) {
        case Some(v) => if (v == "Windows_NT") { exe = ".exe" }
        case None => ()
    }
    let outDir = root + "/target/release/bin"
    if (!exists(Path(outDir))) {
        try {
            Directory.create(Path(outDir), recursive: true)
        } catch (e: Exception) {
            println("[build] cannot create ${outDir}: ${e.message}")
            return 1
        }
    }
    let out = outDir + "/opencodereview" + exe

    // Go sidecar 必须是静态二进制；版本信息固定为 submodule commit，不能借用引擎仓库的 tag。
    setVariable("CGO_ENABLED", "0")
    let ld = "-s -w -X main.Version=${OCR_VERSION} -X main.GitCommit=${OCR_SHORT_COMMIT} -X main.BuildDate=unknown"
    println("[build] building OpenCodeReview ${OCR_SHORT_COMMIT} -> ${out}")
    let rc = run("go", ["build", "-ldflags", ld, "-o", out, "./cmd/opencodereview"], ocrDir)
    if (rc != 0) {
        println("[build] OpenCodeReview build failed (exit ${rc})")
        return 1
    }
    if (!exists(Path(out))) {
        println("[build] OpenCodeReview build reported success but sidecar is missing: ${out}")
        return 1
    }

    // Apache-2.0 与资产 notice 随二进制一起发行；完整 CLI 自带 viewer/provider 图标，不能漏 notice。
    copyIfPresent(ocrDir + "/LICENSE", outDir + "/opencodereview-LICENSE.txt")
    copyIfPresent(ocrDir + "/internal/viewer/static/icons/NOTICE", outDir + "/opencodereview-viewer-icons-NOTICE.txt")
    copyIfPresent(ocrDir + "/pages/public/provider-icons-NOTICE.txt", outDir + "/opencodereview-provider-icons-NOTICE.txt")
    if (!exists(Path(outDir + "/opencodereview-LICENSE.txt"))) {
        println("[build] OpenCodeReview LICENSE is missing from submodule")
        return 1
    }

    println("[build] verifying OpenCodeReview sidecar")
    let verify = run(out, ["version"], root)
    if (verify != 0) {
        println("[build] OpenCodeReview sidecar self-check failed (exit ${verify})")
        return 1
    }
    println("[build] OpenCodeReview sidecar ready (${OCR_COMMIT})")
    return 0
}

main(): Int64 {
    match (Process.current.arguments[0]) {
        case "post-build" => stagePostBuild()
        case _ => 0
    }
}
