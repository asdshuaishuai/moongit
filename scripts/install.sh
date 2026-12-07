#!/bin/sh
# Cambium 安装脚本：构建引擎 + 装到 PATH + 可选构建 macOS 菜单栏应用
set -e

DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="$DIR"
# 命令名 2026-10-03 起是 cambium。CAMBIUM_PREFIX 是新的，
# DEEPGIT_PREFIX 保留为兼容入口（老 shell 配置里可能还写着它）。
PREFIX="${CAMBIUM_PREFIX:-${DEEPGIT_PREFIX:-$HOME/.local/bin}}"

echo "Cambium 安装"
echo "  仓库：$DIR"
echo "  安装到：$PREFIX"
echo

# ------------------------------- 工具链检查 -------------------------------
if ! command -v cjc >/dev/null 2>&1; then
  CJ_HOME="${CANGJIE_HOME:-$HOME/.local/share/cangjie/current}"
  if [ -f "$CJ_HOME/envsetup.sh" ]; then
    # shellcheck disable=SC1090
    . "$CJ_HOME/envsetup.sh" >/dev/null 2>&1
  fi
fi

if ! command -v cjc >/dev/null 2>&1; then
  cat <<'EOF'
[错误] 未找到仓颉编译器 cjc。

请先安装仓颉 SDK（LTS 1.0.5，macOS arm64）：
  1. 打开 https://cangjie-lang.cn/download/1.0.5
  2. 下载 cangjie-sdk-mac-aarch64-1.0.5.tar.gz
  3. 解压后执行：
       mkdir -p ~/.local/share/cangjie
       mv cangjie ~/.local/share/cangjie/1.0.5
       ln -sfn ~/.local/share/cangjie/1.0.5 ~/.local/share/cangjie/current
       echo 'source ~/.local/share/cangjie/current/envsetup.sh' >> ~/.zshrc
  4. 重开终端或 source ~/.zshrc，再运行本脚本

提示：macOS 26+ 系统 SDK 不兼容仓颉自带链接器（ld64.lld 15.0.4）。
      本脚本会自动下载 macOS 15.5 SDK 并裁剪为 ~2MB 极简版。
      如需手动安装源 SDK：https://github.com/joseluisq/macosx-sdks/releases
EOF
  exit 1
fi

CJ_HOME="${CANGJIE_HOME:-$(dirname "$(dirname "$(command -v cjc)")")}"

# 检索顺序：环境变量 → 极简 SDK → 老版 15.x
COMPAT_SDK=""
for CAND in "${DEEPGIT_SDKROOT:-}" "$HOME/.local/share/sdks/MacOSX.minimal/latest" "$HOME/.local/share/sdks/MacOSX15.5.sdk"; do
  if [ -n "$CAND" ] && [ -d "$CAND" ]; then COMPAT_SDK="$CAND"; break; fi
done
if [ -n "$COMPAT_SDK" ]; then
  export SDKROOT="$COMPAT_SDK"
  echo "  使用兼容 SDK：$COMPAT_SDK"
else
  echo "  未找到兼容 SDK，自动下载并裁剪…"
  mkdir -p "$HOME/.local/share/sdks/_cache"
  curl -sL --max-time 600 -o /tmp/deepgit-macos15.5.sdk.tar.xz     "https://github.com/joseluisq/macosx-sdks/releases/download/15.5/MacOSX15.5.sdk.tar.xz"
  if [ ! -s /tmp/deepgit-macos15.5.sdk.tar.xz ]; then
    echo "  [错误] 下载 macOS 15.5 SDK 失败，请检查网络后重试"
    exit 1
  fi
  mkdir -p "$HOME/.local/share/sdks/_cache/macos15.5"
  tar xJf /tmp/deepgit-macos15.5.sdk.tar.xz -C "$HOME/.local/share/sdks/_cache/macos15.5"
  sh "$DIR/scripts/build-minimal-sdk.sh" "$HOME/.local/share/sdks/_cache/macos15.5/MacOSX15.5.sdk"
  rm -rf "$HOME/.local/share/sdks/_cache" /tmp/deepgit-macos15.5.sdk.tar.xz
  export SDKROOT="$HOME/.local/share/sdks/MacOSX.minimal/latest"

  # graph db / confidence db（SQLite 存储，2026-10-12 用户-directed）需要链接系统
  # libsqlite3——极简 SDK 里没有它的 tbd，这里幂等补写（运行时由 dyld shared cache 解析）
  SQLITETBD="$HOME/.local/share/sdks/MacOSX.minimal/latest/usr/lib/libsqlite3.tbd"
  if [ ! -f "${SQLITETBD}" ]; then
    mkdir -p "$(dirname "${SQLITETBD}")"
    printf '%s\n' \
      '--- !tapi-tbd' \
      'tbd-version:     4' \
      'targets:         [ x86_64-macos, arm64-macos ]' \
      "install-name:    '/usr/lib/libsqlite3.dylib'" \
      'current-version: 406' \
      'compatibility-version: 9' \
      'exports:' \
      '  - targets:         [ x86_64-macos, arm64-macos ]' \
      '    symbols:         [ _sqlite3_bind_int64, _sqlite3_bind_text, _sqlite3_close,' \
      '                       _sqlite3_column_int64, _sqlite3_column_text, _sqlite3_errmsg,' \
      '                       _sqlite3_exec, _sqlite3_finalize, _sqlite3_free,' \
      '                       _sqlite3_open_v2, _sqlite3_prepare_v2, _sqlite3_reset,' \
      '                       _sqlite3_step ]' \
      > "${SQLITETBD}"
  fi
fi

# ------------------------------- 构建引擎 -------------------------------
echo "› 构建 deepGit 引擎…"
cd "$ENGINE"
if ! SDKROOT="${SDKROOT:-}" cjpm build > /tmp/deepgit-build.log 2>&1; then
  echo "[错误] 引擎构建失败，完整日志：/tmp/deepgit-build.log"
  sed 's/\x1b\[[0-9;]*m//g' /tmp/deepgit-build.log | grep -E "^(error|\[error)" -A4 | head -30
  exit 1
fi
echo "  构建成功（日志：/tmp/deepgit-build.log）"

BIN=""
for CANDIDATE in \
  "$ENGINE/target/release/bin/main" \
  "$ENGINE/target/release/bin/cambium" \
  "$ENGINE/target/debug/bin/main" \
  "$ENGINE/target/debug/bin/cambium"; do
  if [ -x "$CANDIDATE" ]; then BIN="$CANDIDATE"; break; fi
done

if [ -z "$BIN" ]; then
  echo "[错误] 构建未产出可执行文件"
  exit 1
fi

# 捆绑的 OCR sidecar 由 build.cj 的 post-build 钩子放在引擎同目录。
# 缺它时 `cambium dendro delegate` 在用户机器上必然报「引擎包不完整」，
# 安装就该在这里失败，而不是装一个半残的 CLI。
SIDECAR="$(dirname "$BIN")/opencodereview"
if [ ! -x "$SIDECAR" ]; then
  echo "[错误] 构建未产出 OpenCodeReview sidecar：$SIDECAR"
  echo "       先 cjpm build（post-build 钩子会构建它；--skip-script 会跳过钩子）"
  exit 1
fi
OCR_LICENSE="$(dirname "$BIN")/opencodereview-LICENSE.txt"
if [ ! -f "$OCR_LICENSE" ]; then
  echo "[错误] 构建未产出 OpenCodeReview LICENSE：$OCR_LICENSE"
  exit 1
fi

# ------------------------------- 安装 CLI -------------------------------
mkdir -p "$PREFIX"
# ⚠️ 装的是**包装脚本**，不是裸二进制。原因：仓颉运行时的堆上限由环境变量 `cjHeapSize`
# 决定（**必须带单位**，如 `1gb`；范围 [4MB, 系统内存]），而它只在**进程启动前**生效 ——
# 程序自己改不了，只能在启动器这一层设。默认堆偏小：大仓库的 `graph arch --format
# json|html|scene` 会 `OutOfMemoryError`（实测 deepGit / deepOrca / ddolphin 默认堆下崩、
# `cjHeapSize=1gb` 下恒通过）。客户端按 `~/.local/bin/cambium` 发现引擎，也会走到这里。
cp "$BIN" "$PREFIX/.cambium-bin"
chmod 755 "$PREFIX/.cambium-bin"
# sidecar 装成隐藏名：与真实二进制同目录（resolveOcrSidecar 的同目录探测），
# 又不至于在 `ls` 里冒充一个用户命令。许可证/notice 跟着二进制走（Apache-2.0）。
cp "$SIDECAR" "$PREFIX/.opencodereview"
chmod 755 "$PREFIX/.opencodereview"
cp "$OCR_LICENSE" "$PREFIX/.opencodereview-LICENSE.txt"
for notice in opencodereview-viewer-icons-NOTICE.txt opencodereview-provider-icons-NOTICE.txt; do
  if [ -f "$(dirname "$BIN")/$notice" ]; then
    cp "$(dirname "$BIN")/$notice" "$PREFIX/.$notice"
  fi
done
cat > "$PREFIX/cambium" <<'WRAP'
#!/bin/sh
# Cambium 启动器：给仓颉运行时一个够用的堆（只在未设置时设，尊重调用方的选择）。
if [ -z "${cjHeapSize:-}" ]; then export cjHeapSize=1gb; fi
SELF="$0"
case "$SELF" in */*) ;; *) SELF="$(command -v "$SELF" 2>/dev/null || echo "$SELF")" ;; esac
DIR="$(dirname "$SELF")"
# 捆绑的 OCR sidecar 与真实二进制同目录；显式给绝对路径，避免 PATH 上另一份
# opencodereview（用户自己装的）被当成我们的委托实现。
if [ -z "${CAMBIUM_OCR_BIN:-}" ]; then export CAMBIUM_OCR_BIN="$DIR/.opencodereview"; fi
exec "$DIR/.cambium-bin" "$@"
WRAP
chmod 755 "$PREFIX/cambium"
echo "✓ 已安装：$PREFIX/cambium（启动器；真实二进制：$PREFIX/.cambium-bin；OCR sidecar：$PREFIX/.opencodereview）"

# 兼容软链：老脚本、老习惯里敲的还是 `deepgit`（上上次的名字）或 `moongit`（上次的）。
#
# ⚠️ 引擎的**数据目录仍然是 ~/.deepgit**、文档托管区域标记仍然是
#    `<!-- deepgit:begin -->` —— 这两样是用户既有数据与既有文档里的内容，
#    跟着仓改名会把它们变成孤儿（引擎认不出已托管的区域，于是另开新区）。
#    所以本次只改「命令名」这一层，落在磁盘上的东西一律不动。
#
# 软链而不是拷贝：拷贝会出现两份各自独立、版本不一致的二进制，
# 而 `cambium upgrade` 只更新本体，旧名字那份会永远停在旧版本。
ln -sf cambium "$PREFIX/deepgit"
echo "✓ 兼容软链：$PREFIX/deepgit -> cambium"
# 同理，上一次改名（deepGit → moonGit）留下的命令名 `moongit` 也留一层：已装进用户仓库的
# git 钩子里写的是它，老脚本、老习惯里敲的也是它。
ln -sf cambium "$PREFIX/moongit"
echo "✓ 兼容软链：$PREFIX/moongit -> cambium"

if ! echo ":$PATH:" | grep -q ":$PREFIX:"; then
  echo
  echo "提示：$PREFIX 不在 PATH 中。加入 shell 配置："
  echo "  echo 'export PATH=\"$PREFIX:\$PATH\"' >> ~/.zshrc"
fi

# ------------------------------- 验证 -------------------------------
echo
echo "› 自检："
"$PREFIX/cambium" doctor 2>&1 | head -12
# 装完真的走一遍 cambium → sidecar 的委托接线（preview --help 不落文件）。
if ! "$PREFIX/cambium" dendro delegate preview --help >/dev/null 2>&1; then
  echo "  [错误] 自检失败：cambium 调不动捆绑的 OpenCodeReview sidecar"
  exit 1
fi
echo "  ✓ OCR 委托接线正常（dendro delegate preview --help）"

# macOS 客户端（Canopy.app）单独构建：
#   sh Canopy/macos/build.sh   （在 Canopy 仓库中）

echo
echo "下一步："
echo "  1. 注册项目群：cambium scan ~/dev --depth 4"
echo "  2. 查看进度：  cambium status"
echo "  3. 浅更新：    cambium update"
echo "  4. 装提交钩子：cambium hook install <项目>"
# 注意：这里曾引导配置引擎的 AI 相关键 —— 引擎已 AI 无关，那些键在
# 全仓库零引用（照做只会得到 config 的未知键报错）。
# agent 接入走真实存在的入口：MCP（stdio）或 skill 教学包。
echo "  5. 接入 agent：cambium mcp（stdio JSON-RPC）或 cambium skill install（装教学包）"
echo
echo "  旧命令名 deepgit 仍可用（软链到 cambium）；"
echo "  数据目录 ~/.deepgit 与文档托管区域标记均未改动。"
