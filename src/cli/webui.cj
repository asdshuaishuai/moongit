// webui.cj — `cambium web` 的内嵌单页控制台（HTML / CSS / JS 三份纯字符串）。
//
// 【为什么内嵌】引擎是一个单文件二进制（安装到 ~/.local/libexec/cambium/，按发行脚本不带 web 资源目录）。
// 页面资源跟着二进制走，没有「找不到 assets 目录」的部署形态；也避免任何磁盘静态文件路由（路径穿越面归零）。
//
// 【形状约束】页面分三份：/（HTML 壳）· /app.css · /app.js，全部同源、无外部 CDN/字体/图片
// （离线可用；CSP 在 web.cj 里写死 default-src 'none' + self）。
// JS 不用模板字符串（Cangjie 字符串的 ${} 插值会抢先吃掉），
// 也不含反斜杠转义（Cangjie 字符串会先解释一遍）——拼 HTML 一律字符串相加。
// 源 lint（util/paths.cj）把本文件与其它非 web.cj 文件一样扫描网络关键词，所以这里
// 连注释/字符串里都不出现那组词。
//
// 【交互范围】总览 / 项目（状态 · 里程碑 · 日志 · 文档 · 提交 · 图谱 · 操作）/ 速度。
// 读写都走同源 /api/*，服务端复用 CLI 层同一个 payload 构造点（statusEnvelope /
// milestoneListEnvelope / journalJsonEnvelope / docsPayload / gitLogPayload / velocityPayload /
// renderIndexCore / renderArchCore / runUpdate / runDeep / runTrack / runGitOp）。
package cambium.cli

func webConsoleHtml(): String {
    return """
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Cambium · 引擎控制台</title>
<link rel="stylesheet" href="/app.css">
</head>
<body>
<div class="shell">
  <aside class="side">
    <div class="brand">
      <div class="mark" aria-hidden="true"><i></i><i></i><i></i></div>
      <div class="brand-text"><b>Cambium</b><span>引擎控制台</span></div>
    </div>
    <nav class="nav" id="nav">
      <a href="#/overview" data-nav="overview">总览</a>
      <a href="#/projects" data-nav="projects">项目</a>
      <a href="#/velocity" data-nav="velocity">速度</a>
    </nav>
    <div class="side-foot">
      <div class="conn" id="conn"><span class="dot"></span><span id="connText">连接中…</span></div>
      <div class="ver" id="engineVer">—</div>
    </div>
  </aside>
  <main class="main">
    <header class="topbar">
      <div class="titles"><h1 id="pageTitle">总览</h1><p id="pageSub" class="sub"></p></div>
      <div class="top-actions"><span id="topExtra"></span><button class="btn ghost" id="refreshBtn" title="重新加载当前视图">刷新</button></div>
    </header>
    <section id="view" class="view"><div class="loading">加载中…</div></section>
  </main>
</div>
<div id="toasts" class="toasts"></div>
<script src="/app.js"></script>
</body>
</html>
"""
}

func webConsoleCss(): String {
    return """
:root{--bg:#080d17;--bg2:#0c1524;--panel:#0f1826;--panel2:#142031;--line:#22334a;--line2:#1a2a3f;--text:#e6f0ff;--muted:#8fa3bd;--muted2:#667a95;--green:#59f0b8;--green2:#2bb889;--cyan:#5fdcff;--amber:#ffc857;--red:#ff6b8a;--violet:#b69cff;--blue:#82a8ff;--radius:14px;--mono:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;--sans:Inter,-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif}
*{box-sizing:border-box}
html,body{margin:0;min-height:100%;background:var(--bg);color:var(--text);font-family:var(--sans);font-size:14px;-webkit-font-smoothing:antialiased}
body{background:radial-gradient(ellipse at 30% -10%,rgba(49,93,130,.22),transparent 46%),radial-gradient(ellipse at 90% 110%,rgba(89,240,184,.06),transparent 42%),var(--bg)}
a{color:var(--cyan);text-decoration:none}
button,input,select{font:inherit}
button{cursor:pointer}
.mono{font-family:var(--mono)}
.muted{color:var(--muted)}
.tone-red{color:var(--red)}
.tone-amber{color:var(--amber)}
.shell{display:grid;grid-template-columns:232px minmax(0,1fr);height:100vh}
.side{display:flex;flex-direction:column;gap:18px;padding:22px 16px;background:linear-gradient(180deg,#0c1626 0%,#080d17 100%);border-right:1px solid var(--line2);min-height:0}
.brand{display:flex;align-items:center;gap:12px;padding:2px 6px 4px}
.mark{position:relative;width:36px;height:36px;border-radius:11px;background:linear-gradient(145deg,#59f0b8,#2bb889 55%,#1c7a63);box-shadow:0 6px 22px rgba(89,240,184,.22);display:flex;align-items:flex-end;justify-content:center;gap:3px;padding-bottom:9px}
.mark i{display:block;width:4px;border-radius:2px;background:#062018}
.mark i:nth-child(1){height:8px;opacity:.75}
.mark i:nth-child(2){height:14px}
.mark i:nth-child(3){height:11px;opacity:.85}
.brand-text{display:flex;flex-direction:column;line-height:1.25}
.brand-text b{font-size:17px;letter-spacing:.2px}
.brand-text span{font-size:11px;color:var(--muted);letter-spacing:1.5px}
.nav{display:flex;flex-direction:column;gap:4px;margin-top:6px}
.nav a{display:flex;align-items:center;gap:9px;padding:9px 12px;border-radius:9px;color:var(--muted);font-size:14px;transition:background .14s,color .14s}
.nav a:before{content:"";width:6px;height:6px;border-radius:50%;background:var(--muted2);transition:background .14s,box-shadow .14s}
.nav a:hover{background:rgba(127,168,255,.07);color:var(--text)}
.nav a.active{background:rgba(95,220,255,.10);color:var(--text);box-shadow:inset 2px 0 0 var(--green)}
.nav a.active:before{background:var(--green);box-shadow:0 0 8px rgba(89,240,184,.8)}
.side-foot{margin-top:auto;display:flex;flex-direction:column;gap:6px;padding:12px 10px 2px;border-top:1px solid var(--line2)}
.conn{display:flex;align-items:center;gap:8px;font-size:12px;color:var(--muted)}
.conn .dot{width:8px;height:8px;border-radius:50%;background:var(--green);box-shadow:0 0 10px rgba(89,240,184,.75)}
.conn.off .dot{background:var(--red);box-shadow:0 0 10px rgba(255,107,138,.75)}
.conn.off{color:var(--red)}
.ver{font-size:11px;color:var(--muted2);font-family:var(--mono)}
.main{overflow-y:auto;min-width:0;padding:0 34px 64px}
.topbar{position:sticky;top:0;z-index:5;display:flex;align-items:flex-end;justify-content:space-between;gap:16px;padding:24px 0 14px;background:linear-gradient(180deg,rgba(8,13,23,.97) 72%,rgba(8,13,23,0));backdrop-filter:blur(10px)}
.titles h1{margin:0;font-size:24px;font-weight:700;letter-spacing:-.2px}
.titles .sub{margin:4px 0 0;color:var(--muted);font-size:12.5px;min-height:18px;word-break:break-all}
.top-actions{display:flex;align-items:center;gap:10px;flex-shrink:0}
.view{display:flex;flex-direction:column;gap:16px;animation:fadeUp .2s ease-out}
@keyframes fadeUp{from{opacity:0;transform:translateY(6px)}to{opacity:1;transform:none}}
.card{background:linear-gradient(180deg,rgba(21,36,56,.92),rgba(13,22,36,.94));border:1px solid var(--line);border-radius:var(--radius);padding:18px 20px;box-shadow:0 14px 34px rgba(0,0,0,.20)}
.card-head{display:flex;align-items:baseline;justify-content:space-between;gap:12px;margin-bottom:12px}
.card-head h2{margin:0;font-size:15px;font-weight:650;letter-spacing:.1px}
.card p{margin:0 0 12px;line-height:1.65}
.stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:14px}
.stat{background:linear-gradient(160deg,rgba(24,42,66,.95),rgba(13,22,36,.95));border:1px solid var(--line);border-radius:var(--radius);padding:16px 18px;position:relative;overflow:hidden}
.stat:before{content:"";position:absolute;inset:0 0 auto 0;height:1px;background:linear-gradient(90deg,transparent,rgba(95,220,255,.5),transparent);opacity:.55}
.stat-label{font-size:11.5px;letter-spacing:1.1px;text-transform:uppercase;color:var(--muted)}
.stat-value{margin-top:7px;font-size:26px;font-weight:700;letter-spacing:-.4px;font-variant-numeric:tabular-nums}
.stat-value small{font-size:13px;font-weight:500;color:var(--muted)}
.stat-note{margin-top:6px;font-size:12px;color:var(--muted);line-height:1.5}
.chip{display:inline-flex;align-items:center;gap:4px;padding:2px 8px;border-radius:99px;border:1px solid var(--line);background:rgba(127,168,255,.07);color:var(--muted);font-size:11.5px;line-height:1.5;white-space:nowrap;vertical-align:middle}
.chip.green{border-color:rgba(89,240,184,.35);background:rgba(89,240,184,.10);color:var(--green)}
.chip.amber{border-color:rgba(255,200,87,.35);background:rgba(255,200,87,.10);color:var(--amber)}
.chip.red{border-color:rgba(255,107,138,.4);background:rgba(255,107,138,.11);color:var(--red)}
.chip.blue{border-color:rgba(95,220,255,.32);background:rgba(95,220,255,.09);color:var(--cyan)}
.chip.gray{color:var(--muted2)}
.banner{border-radius:10px;padding:10px 13px;font-size:13px;line-height:1.6;border:1px solid var(--line);background:rgba(127,168,255,.06);color:var(--muted);margin:8px 0}
.banner b{color:var(--text)}
.banner.err{border-color:rgba(255,107,138,.38);background:rgba(255,107,138,.08);color:#ffc2cf}
.banner.warn{border-color:rgba(255,200,87,.36);background:rgba(255,200,87,.07);color:#ffe2a8}
.banner.info{border-color:rgba(95,220,255,.28);background:rgba(95,220,255,.06);color:#bfe9ff}
.list{display:flex;flex-direction:column}
.row{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:11px 10px;border-radius:10px;color:var(--text);border-bottom:1px solid var(--line2);transition:background .12s}
.row:last-child{border-bottom:0}
.row:hover{background:rgba(127,168,255,.06)}
.row.static{cursor:default}
.row-title{font-weight:600;display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.row-sub{margin-top:3px;color:var(--muted);font-size:12.5px;line-height:1.5}
.row-side{color:var(--muted);font-size:12px;text-align:right;white-space:nowrap}
.langs{display:flex;flex-direction:column;gap:8px}
.lang-row{display:grid;grid-template-columns:110px 1fr 56px;align-items:center;gap:12px;font-size:12.5px}
.lang-name{color:var(--muted);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.lang-bar{height:7px;border-radius:99px;background:rgba(127,168,255,.10);overflow:hidden}
.lang-bar i{display:block;height:100%;border-radius:99px;background:linear-gradient(90deg,#2bb889,#59f0b8)}
.lang-num{text-align:right;font-variant-numeric:tabular-nums;color:var(--muted)}
.proj-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:14px}
.proj-card{display:flex;flex-direction:column;gap:8px;padding:17px 18px;border-radius:var(--radius);border:1px solid var(--line);background:linear-gradient(170deg,rgba(22,39,62,.92),rgba(13,22,36,.94));color:var(--text);transition:transform .14s,border-color .14s,box-shadow .14s}
.proj-card:hover{transform:translateY(-2px);border-color:rgba(95,220,255,.45);box-shadow:0 14px 32px rgba(0,0,0,.32)}
.proj-top{display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-size:15px}
.proj-path{font-size:11.5px;color:var(--muted2);word-break:break-all}
.proj-headline{color:var(--text);font-size:13px;line-height:1.5}
.proj-meta{display:flex;flex-wrap:wrap;gap:10px;color:var(--muted);font-size:12px}
.hint{margin-top:6px;color:var(--muted);font-size:12.5px;line-height:1.7}
.hint code{font-family:var(--mono);background:rgba(127,168,255,.09);padding:1px 6px;border-radius:5px;color:var(--cyan)}
.empty{padding:34px 26px;text-align:center;color:var(--muted);line-height:1.8}
.empty h2{margin:0 0 8px;font-size:17px;color:var(--text)}
.loading{color:var(--muted);padding:34px 4px;font-size:13px}
.detail-head{padding-bottom:0}
.detail-title{display:flex;align-items:center;gap:10px;flex-wrap:wrap;font-size:19px}
.detail-meta{display:flex;align-items:center;flex-wrap:wrap;gap:12px;margin-top:7px;color:var(--muted);font-size:12px;word-break:break-all}
.tabs{display:flex;gap:4px;margin-top:16px;flex-wrap:wrap}
.tab{padding:8px 13px;border-radius:9px 9px 0 0;color:var(--muted);font-size:13px;border:1px solid transparent;border-bottom:0}
.tab:hover{color:var(--text);background:rgba(127,168,255,.06)}
.tab.active{color:var(--text);background:linear-gradient(180deg,rgba(95,220,255,.12),rgba(95,220,255,.03));border-color:var(--line);box-shadow:inset 0 2px 0 var(--green)}
.headline{font-size:17px;font-weight:650;line-height:1.5}
.overall{margin-top:6px;color:var(--muted);font-size:13px;line-height:1.65}
.notes{margin:8px 0 0;padding-left:18px;color:var(--muted);font-size:13px;line-height:1.7}
.notes li{margin:2px 0}
.kv{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:2px 22px;margin-top:14px;border-top:1px solid var(--line2);padding-top:12px}
.kv-row{display:flex;gap:12px;padding:6px 0;font-size:12.5px;border-bottom:1px dashed rgba(34,51,74,.55)}
.kv-row>span{flex:0 0 92px;color:var(--muted2)}
.kv-row>div{color:var(--text);word-break:break-word;line-height:1.55}
.table-wrap{overflow-x:auto}
.table{width:100%;border-collapse:collapse;font-size:12.5px}
.table th{text-align:left;color:var(--muted2);font-weight:500;padding:7px 10px;border-bottom:1px solid var(--line);white-space:nowrap}
.table td{padding:8px 10px;border-bottom:1px solid var(--line2);vertical-align:top}
.table tr:last-child td{border-bottom:0}
.table td.wrap{min-width:220px;line-height:1.55;color:var(--muted)}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:7px 14px;border-radius:9px;border:1px solid var(--line);background:rgba(127,168,255,.06);color:var(--text);font-size:13px;line-height:1.4;transition:border-color .14s,background .14s,transform .1s;white-space:nowrap}
.btn:hover{border-color:rgba(95,220,255,.45);background:rgba(127,168,255,.12)}
.btn:active{transform:translateY(1px)}
.btn:focus-visible,select:focus-visible,input:focus-visible{outline:2px solid #6d9cff;outline-offset:2px}
.btn.primary{border-color:transparent;background:linear-gradient(135deg,#59f0b8,#33c9a0);color:#052018;font-weight:650}
.btn.primary:hover{background:linear-gradient(135deg,#6ff5c2,#3ed4ab)}
.btn.ghost{background:transparent}
.btn.danger{border-color:rgba(255,107,138,.4);color:#ffb3c3;background:rgba(255,107,138,.07)}
.btn.danger:hover{background:rgba(255,107,138,.16)}
.btn.small{padding:4px 10px;font-size:12px;border-radius:7px}
.btn[disabled]{opacity:.55;cursor:default;transform:none}
.btn.busy{position:relative;color:transparent!important}
.btn.busy:after{content:"";position:absolute;width:13px;height:13px;border-radius:50%;border:2px solid rgba(255,255,255,.35);border-top-color:#fff;animation:spin .7s linear infinite}
.btn.primary.busy:after{border-color:rgba(5,32,24,.35);border-top-color:#052018}
@keyframes spin{to{transform:rotate(360deg)}}
.filters{display:flex;align-items:flex-end;gap:12px;flex-wrap:wrap}
.filters label,.form-grid label{display:flex;flex-direction:column;gap:5px;font-size:12px;color:var(--muted)}
input[type=text],input[type=date],select{background:rgba(7,13,23,.75);border:1px solid var(--line);border-radius:8px;color:var(--text);padding:6px 9px;font-size:13px;min-width:120px}
input::placeholder{color:var(--muted2)}
.toolbar{display:flex;align-items:flex-end;justify-content:space-between;gap:14px;flex-wrap:wrap}
.form-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px;align-items:end}
.form-grid label.wide{grid-column:span 2}
.form-actions{grid-column:1/-1;display:flex;justify-content:flex-start;margin-top:2px}
.ms-list{display:flex;flex-direction:column;gap:10px}
.ms-item{display:flex;justify-content:space-between;gap:16px;padding:13px 14px;border:1px solid var(--line2);border-radius:11px;background:rgba(10,18,31,.55)}
.ms-main{min-width:0}
.ms-title{display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-size:14px}
.ms-desc{margin-top:5px;color:var(--muted);font-size:12.5px;line-height:1.55}
.ms-meta{margin-top:5px;color:var(--muted2);font-size:12px;line-height:1.55}
.ms-actions{display:flex;align-items:flex-start;gap:6px;flex-shrink:0;flex-wrap:wrap}
.timeline{display:flex;flex-direction:column;gap:12px}
.tl-item{padding:14px 16px}
.tl-head{display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-size:12.5px;color:var(--muted)}
.tl-meta{margin-top:7px;color:var(--muted2);font-size:12px}
.tl-summary{margin-top:5px;line-height:1.65;font-size:13.5px}
.doc-pre{margin:0;padding:14px 16px;border-radius:10px;border:1px solid var(--line2);background:rgba(6,11,20,.72);color:#cfe0f5;font-family:var(--mono);font-size:12.5px;line-height:1.7;max-height:520px;overflow:auto;white-space:pre-wrap;word-break:break-word}
.code-block{margin:8px 0 0;padding:12px 14px;border-radius:10px;border:1px solid var(--line2);background:rgba(6,11,20,.72);color:#cfe0f5;font-family:var(--mono);font-size:12px;line-height:1.65;max-height:420px;overflow:auto;white-space:pre-wrap;word-break:break-word}
.commits{display:flex;flex-direction:column}
.commit{display:flex;gap:14px;padding:10px 6px;border-bottom:1px solid var(--line2)}
.commit:last-child{border-bottom:0}
.sha{color:var(--cyan);font-size:12px;padding-top:2px;width:66px;flex-shrink:0}
.commit-subject{font-size:13.5px;line-height:1.5}
.commit-meta{margin-top:3px;color:var(--muted2);font-size:12px;line-height:1.6}
.chips{display:flex;flex-wrap:wrap;gap:6px}
.seg{display:inline-flex;gap:6px}
.graph-bar{display:flex;align-items:center;justify-content:space-between;gap:14px;flex-wrap:wrap}
.graph-actions{display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.check{display:inline-flex;align-items:center;gap:7px;font-size:12.5px;color:var(--muted);cursor:pointer}
.graph-status{margin-top:12px;font-size:12.5px;color:var(--muted);display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.iframe-wrap{margin-top:2px;border:1px solid var(--line);border-radius:var(--radius);overflow:hidden;background:#080d17;box-shadow:0 16px 38px rgba(0,0,0,.30)}
.iframe-wrap iframe{display:block;width:100%;height:660px;border:0}
.action-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:14px}
.action-grid .card{display:flex;flex-direction:column;align-items:flex-start;gap:10px}
.action-grid .card .card-head{margin-bottom:0}
.action-grid .filters{align-items:flex-end}
.result-card{margin-top:2px}
.vel-card{display:flex;flex-direction:column;gap:14px}
.vel-stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px}
.vel-stat{padding:12px 14px;border:1px solid var(--line2);border-radius:11px;background:rgba(10,18,31,.55)}
.vel-val{font-size:22px;font-weight:700;margin-top:4px;font-variant-numeric:tabular-nums}
.vel-note{margin-top:4px;color:var(--muted);font-size:12px;line-height:1.55}
.chart-wrap{border:1px solid var(--line2);border-radius:12px;padding:14px 16px 10px;background:rgba(8,14,24,.55)}
.chart{display:flex;align-items:flex-end;gap:5px;height:150px}
.bar-col{flex:1;min-width:6px;height:100%;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;gap:3px}
.bar-val{font-size:10.5px;color:var(--muted);height:14px;font-variant-numeric:tabular-nums}
.bar{width:100%;max-width:26px;border-radius:4px 4px 2px 2px;background:linear-gradient(180deg,#59f0b8,#2bb889);min-height:2px;transition:filter .12s}
.bar-col:hover .bar{filter:brightness(1.18)}
.bar.partial{background:repeating-linear-gradient(135deg,rgba(89,240,184,.85) 0 3px,rgba(43,184,137,.35) 3px 6px)}
.bar-lab{font-size:9.5px;color:var(--muted2);white-space:nowrap;overflow:hidden;max-width:100%;height:13px}
.chart-note{margin-top:7px;color:var(--muted2);font-size:11.5px;line-height:1.5}
.months{display:flex;flex-wrap:wrap;gap:6px}
.inline-field{display:inline-flex;align-items:center;gap:8px;font-size:12.5px;color:var(--muted)}
.toasts{position:fixed;right:22px;top:20px;z-index:50;display:flex;flex-direction:column;gap:10px;max-width:min(420px,86vw)}
.toast{padding:11px 15px;border-radius:11px;border:1px solid var(--line);background:rgba(15,24,38,.97);color:var(--text);font-size:13px;line-height:1.55;box-shadow:0 16px 36px rgba(0,0,0,.45);border-left:3px solid var(--cyan);animation:toastIn .2s ease-out;word-break:break-word}
.toast.ok{border-left-color:var(--green)}
.toast.err{border-left-color:var(--red)}
.toast.warn{border-left-color:var(--amber)}
.toast.out{opacity:0;transform:translateY(-4px);transition:opacity .22s,transform .22s}
@keyframes toastIn{from{opacity:0;transform:translateX(10px)}to{opacity:1;transform:none}}
::-webkit-scrollbar{width:10px;height:10px}
::-webkit-scrollbar-thumb{background:rgba(127,168,255,.16);border-radius:99px;border:2px solid transparent;background-clip:content-box}
::-webkit-scrollbar-thumb:hover{background:rgba(127,168,255,.30);border:2px solid transparent;background-clip:content-box}
::-webkit-scrollbar-track{background:transparent}
@media (max-width:900px){
  .shell{grid-template-columns:1fr;grid-template-rows:auto 1fr}
  .side{flex-direction:row;align-items:center;padding:12px 14px;border-right:0;border-bottom:1px solid var(--line2);gap:12px;overflow-x:auto}
  .nav{flex-direction:row;margin-top:0}
  .side-foot{margin-top:0;flex-direction:row;align-items:center;border-top:0;padding:0 0 0 10px;border-left:1px solid var(--line2)}
  .main{padding:0 18px 48px}
  .topbar{padding-top:16px}
  .proj-grid,.action-grid{grid-template-columns:1fr}
  .ms-item{flex-direction:column}
  .graph-bar{align-items:flex-start}
}
@media (prefers-reduced-motion:reduce){
  *{animation:none!important;transition:none!important}
}
"""
}

func webConsoleJs(): String {
    return """
(function () {
  'use strict';

  var state = {
    route: { name: 'overview', id: '', tab: '' },
    seq: 0,
    weeks: 12,
    journalBranch: '',
    journalLimit: 20,
    gitLimit: 50,
    graphKind: 'index',
    graphConf: false,
    lastProjectId: '',
    lastResult: null,
    health: null
  };

  var TABS = [['status', '状态'], ['milestones', '里程碑'], ['journal', '日志'], ['docs', '文档'], ['commits', '提交'], ['graph', '图谱'], ['actions', '操作']];

  function $(id) { return document.getElementById(id); }

  function esc(v) {
    if (v === null || v === undefined) { return ''; }
    return String(v).split('&').join('&amp;').split('<').join('&lt;').split('>').join('&gt;').split('"').join('&quot;').split(String.fromCharCode(39)).join('&#39;');
  }

  function fmtNum(v) {
    if (typeof v !== 'number' || isNaN(v)) { return '?'; }
    var s = String(Math.round(v));
    var neg = s.charAt(0) === '-';
    if (neg) { s = s.slice(1); }
    var out = '';
    while (s.length > 3) { out = ',' + s.slice(-3) + out; s = s.slice(0, -3); }
    out = s + out;
    return neg ? '-' + out : out;
  }

  function fmt1(v) {
    if (typeof v !== 'number' || isNaN(v) || v < 0) { return '?'; }
    return v.toFixed(1);
  }

  function signed(v) {
    if (typeof v !== 'number' || isNaN(v)) { return '?'; }
    return (v > 0 ? '+' : '') + v;
  }

  function fmtTime(iso) {
    if (!iso) { return '—'; }
    var s = String(iso);
    var i = s.indexOf('T');
    if (i > 0) { s = s.slice(0, i) + ' ' + s.slice(i + 1, i + 9); }
    return s;
  }

  function modeLabel(mode) {
    if (mode === 'shallow') { return '浅更新'; }
    if (mode === 'deep') { return '深度更新'; }
    if (mode === 'track') { return '快照'; }
    return mode || '—';
  }

  function trendChip(trend) {
    if (trend === 'up') { return '<span class="chip green">上升</span>'; }
    if (trend === 'down') { return '<span class="chip red">下降</span>'; }
    if (trend === 'flat') { return '<span class="chip">持平</span>'; }
    return '<span class="chip amber">未知</span>';
  }

  function msChip(status) {
    if (status === 'done') { return '<span class="chip green">已达成</span>'; }
    if (status === 'dropped') { return '<span class="chip gray">已放弃</span>'; }
    if (status === 'open') { return '<span class="chip blue">进行中</span>'; }
    if (status === 'unknown') { return '<span class="chip amber">无法核验</span>'; }
    return '<span class="chip amber">无法核验' + (status ? '：' + esc(status) : '') + '</span>';
  }

  function milestoneWhen(m) {
    var parts = [];
    if (m.targetDate) {
      parts.push('目标 ' + m.targetDate);
      if (m.daysToTarget === -1) { parts.push('日期无效'); }
      else if (m.daysToTarget >= 0) { parts.push('还剩 ' + m.daysToTarget + ' 天'); }
      else { parts.push('逾期 ' + (-m.daysToTarget) + ' 天'); }
    }
    if (m.commitsSince === -1 || m.commitsSinceReadable === false) { parts.push('提交数未知'); }
    else if (m.commitsSince > 0) { parts.push('创建以来 ' + m.commitsSince + ' 提交'); }
    if (m.tagReached) { parts.push('tag 已达成'); }
    return parts.length ? parts.join(' · ') : '未设目标日期';
  }

  function shortWeek(key) {
    var parts = String(key).split('-');
    return parts.length > 1 ? parts[1] : key;
  }

  function api(path, opts) {
    opts = opts || {};
    var init = { method: opts.method || 'GET', headers: {} };
    if (opts.body !== undefined) {
      init.headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(opts.body);
    }
    return fetch(path, init).then(function (res) {
      return res.text().then(function (txt) {
        var data = null;
        try { data = txt ? JSON.parse(txt) : null; } catch (e) { data = null; }
        if (!res.ok) {
          var msg = data && data.message ? data.message : ('HTTP ' + res.status);
          var err = new Error(msg);
          err.status = res.status;
          err.code = data && data.code ? data.code : '';
          throw err;
        }
        return data;
      });
    });
  }

  function toast(kind, msg) {
    var box = document.createElement('div');
    box.className = 'toast ' + kind;
    box.textContent = msg;
    $('toasts').appendChild(box);
    setTimeout(function () {
      box.classList.add('out');
      setTimeout(function () { if (box.parentNode) { box.parentNode.removeChild(box); } }, 260);
    }, kind === 'err' ? 8000 : 3800);
  }

  function runAction(btn, fn) {
    if (btn) { btn.disabled = true; btn.classList.add('busy'); }
    Promise.resolve().then(fn).catch(function (e) {
      toast('err', (e && e.message) ? e.message : String(e));
    }).then(function () {
      if (btn) { btn.disabled = false; btn.classList.remove('busy'); }
    });
  }

  function setSub(s) { $('pageSub').textContent = s || ''; }

  function failView(seq) {
    return function (e) {
      if (seq !== state.seq) { return; }
      $('view').innerHTML = '<div class="card"><div class="banner err">' + esc((e && e.message) ? e.message : String(e)) + '</div><button class="btn" data-act="retry">重试</button></div>';
    };
  }

  function tabFail(seq) {
    return function (e) {
      if (seq !== state.seq) { return; }
      var el = $('tabBody');
      if (el) {
        el.innerHTML = '<div class="card"><div class="banner err">' + esc((e && e.message) ? e.message : String(e)) + '</div><button class="btn" data-act="retry">重试</button></div>';
      }
    };
  }

  function loadHealth() {
    return api('/api/health').then(function (h) {
      state.health = h;
      $('conn').classList.remove('off');
      $('connText').textContent = '引擎在线';
      $('engineVer').textContent = 'v' + h.version + ' · Cangjie ' + h.cangjie;
    }).catch(function (e) {
      $('conn').classList.add('off');
      $('connText').textContent = '连接中断';
      throw e;
    });
  }

  // ------------------------------ 路由 ------------------------------

  function parseHash() {
    var h = location.hash || '#/overview';
    if (h.indexOf('#/') === 0) { h = h.slice(2); }
    var parts = h.split('/');
    var name = parts[0] || 'overview';
    if (name === 'projects' && parts[1]) {
      var id = '';
      try { id = decodeURIComponent(parts[1]); } catch (e) { id = parts[1]; }
      return { name: 'projects', id: id, tab: parts[2] || 'status' };
    }
    if (name === 'projects') { return { name: 'projects', id: '', tab: '' }; }
    if (name === 'velocity') { return { name: 'velocity', id: '', tab: '' }; }
    return { name: 'overview', id: '', tab: '' };
  }

  function render() {
    state.route = parseHash();
    var r = state.route;
    var seq = ++state.seq;
    var navKey = r.name === 'projects' ? 'projects' : r.name;
    var links = document.querySelectorAll('#nav a');
    for (var i = 0; i < links.length; i++) {
      links[i].classList.toggle('active', links[i].getAttribute('data-nav') === navKey);
    }
    $('topExtra').innerHTML = '';
    if (r.name === 'overview') {
      $('pageTitle').textContent = '总览';
      renderOverview(seq);
    } else if (r.name === 'projects' && !r.id) {
      $('pageTitle').textContent = '项目';
      renderProjects(seq);
    } else if (r.name === 'projects') {
      renderProjectDetail(seq, r.id, r.tab);
    } else {
      $('pageTitle').textContent = '速度';
      renderVelocity(seq);
    }
  }

  // ------------------------------ 总览 ------------------------------

  function statCard(label, value, note) {
    return '<div class="stat"><div class="stat-label">' + esc(label) + '</div><div class="stat-value">' + value + '</div>' + (note ? '<div class="stat-note">' + note + '</div>' : '') + '</div>';
  }

  function renderOverview(seq) {
    setSub('跨项目脉搏 · 里程碑 · 语言分布');
    $('view').innerHTML = '<div class="loading">加载中…</div>';
    Promise.all([api('/api/dashboard'), api('/api/status')]).then(function (res) {
      if (seq !== state.seq) { return; }
      var d = res[0] || {};
      var st = res[1] || {};
      var p = d.projects || {};
      var w = d.work || {};
      var ms = d.milestones || {};
      var counts = ms.counts || {};
      var items = ms.items || [];
      var langs = d.languages || [];
      var statuses = st.projects || [];
      var h = [];

      if ((p.registered || 0) === 0) {
        h.push('<div class="empty card"><h2>还没有注册任何项目</h2><p>先在终端里注册项目，然后回到这里点右上角「刷新」：</p><pre class="code-block">cambium scan &lt;根目录&gt;' + String.fromCharCode(10) + 'cambium add &lt;项目路径&gt;</pre></div>');
        $('view').innerHTML = h.join('');
        return;
      }

      var failedNote = (p.failed || 0) > 0 ? '<span class="tone-red">' + p.failed + ' 个读取失败</span>' : '活跃 7 天 ' + fmtNum(p.active7d || 0) + ' · 30 天 ' + fmtNum(p.active30d || 0);
      h.push('<div class="stats">');
      h.push(statCard('项目', fmtNum(p.listed || 0) + ' <small>/ ' + fmtNum(p.registered || 0) + '</small>', failedNote + ((p.excludedDisabled || 0) > 0 ? ' · 已停用 ' + p.excludedDisabled : '')));
      h.push(statCard('分支与工作面', fmtNum(w.branches || 0) + ' <small>分支</small>', '待合入 ' + (w.mergeCandidates || 0) + ' · 未跟踪 ' + (w.untrackedFiles || 0) + ' · stash ' + (w.stashes || 0) + ((w.untrackedFailed || 0) > 0 ? ' · <span class="tone-red">' + w.untrackedFailed + ' 个项目读不到未跟踪数</span>' : '')));
      var overdue = 0;
      for (var i = 0; i < items.length; i++) { if (items[i].overdue) { overdue++; } }
      var msNote = '已完成 ' + (counts.done || 0) + ' · 已放弃 ' + (counts.dropped || 0) + (overdue > 0 ? ' · <span class="tone-amber">逾期 ' + overdue + '</span>' : '');
      h.push(statCard('里程碑', fmtNum(counts.open || 0) + ' <small>进行中</small>', msNote));
      var langNote = (d.languagesTopCut ? '仅显示前 ' + langs.length + ' 种' : '全部语言') + ((d.languagesTruncated) ? ' · 部分项目文件数触顶' : '');
      h.push(statCard('语言', fmtNum(langs.length) + ' <small>种</small>', langNote));
      h.push('</div>');

      if ((p.failed || 0) > 0) {
        for (var i = 0; i < statuses.length; i++) {
          if (statuses[i].error) {
            h.push('<div class="banner err"><b>' + esc(statuses[i].name) + '</b> 读取失败：' + esc(statuses[i].error) + '</div>');
          }
        }
      }
      if ((d.languagesFailed || 0) > 0) {
        var reasons = (d.languagesFailedReasons || []).map(esc).join('；');
        h.push('<div class="banner warn">' + d.languagesFailed + ' 个项目的语言采集失败' + (reasons ? '：' + reasons : '') + '</div>');
      }
      if (counts.degraded) {
        h.push('<div class="banner err"><b>milestones.json 读不出来</b>（已保留 .corrupt 副本）；写操作会被拒绝，请先恢复或确认后删除该文件。</div>');
      }

      h.push('<div class="card"><div class="card-head"><h2>项目脉搏</h2><span class="muted">' + statuses.length + ' 个项目</span></div><div class="list">');
      if (!statuses.length) { h.push('<div class="muted">没有可列出的项目。</div>'); }
      for (var i = 0; i < statuses.length; i++) {
        var s = statuses[i];
        if (s.error) {
          h.push('<div class="row static"><div class="row-main"><div class="row-title">' + esc(s.name) + ' <span class="chip red">读取失败</span></div><div class="row-sub">' + esc(s.error) + '</div></div></div>');
          continue;
        }
        h.push('<a class="row" href="#/projects/' + encodeURIComponent(s.id) + '/status"><div class="row-main"><div class="row-title">' + esc(s.name) + (s.kind === 'git' ? ' <span class="chip">git</span>' : ' <span class="chip gray">非 git</span>') + (s.currentBranch ? ' <span class="chip blue">' + esc(s.currentBranch) + '</span>' : '') + '</div><div class="row-sub">' + esc(s.headline || '') + '</div></div><div class="row-side">' + (s.lastCommitAgo ? esc(s.lastCommitAgo) : '') + ((s.userDirtyCount || 0) > 0 ? ' · <span class="tone-amber">' + s.userDirtyCount + ' 处未提交</span>' : '') + '</div></a>');
      }
      h.push('</div></div>');

      h.push('<div class="card"><div class="card-head"><h2>里程碑</h2><span class="muted">' + items.length + ' 条</span></div>');
      if (!items.length) {
        h.push('<div class="muted">还没有里程碑。进入项目详情的「里程碑」页添加。</div>');
      } else {
        h.push('<div class="list">');
        for (var i = 0; i < items.length; i++) {
          var m = items[i];
          h.push('<a class="row" href="#/projects/' + encodeURIComponent(m.projectId) + '/milestones"><div class="row-main"><div class="row-title">' + esc(m.name) + ' ' + msChip(m.status) + '</div><div class="row-sub">' + esc(m.projectName) + (m.description ? ' · ' + esc(m.description) : '') + '</div></div><div class="row-side">' + esc(milestoneWhen(m)) + '</div></a>');
        }
        h.push('</div>');
      }
      h.push('</div>');

      h.push('<div class="card"><div class="card-head"><h2>语言分布</h2><span class="muted">' + langs.length + ' 种</span></div>');
      if (!langs.length) {
        h.push('<div class="muted">未采集到任何语言。</div>');
      } else {
        var total = 0;
        for (var i = 0; i < langs.length; i++) { total += langs[i].count || 0; }
        h.push('<div class="langs">');
        for (var i = 0; i < langs.length; i++) {
          var l = langs[i];
          var pct = total > 0 ? Math.max(2, Math.round(((l.count || 0) / total) * 100)) : 0;
          h.push('<div class="lang-row"><span class="lang-name">' + esc(l.language) + '</span><span class="lang-bar"><i style="width:' + pct + '%"></i></span><span class="lang-num">' + fmtNum(l.count) + '</span></div>');
        }
        h.push('</div>');
      }
      h.push('</div>');

      $('view').innerHTML = h.join('');
    }).catch(failView(seq));
  }

  // ------------------------------ 项目列表 ------------------------------

  function renderProjects(seq) {
    setSub('已注册的仓库');
    $('view').innerHTML = '<div class="loading">加载中…</div>';
    Promise.all([api('/api/projects'), api('/api/status')]).then(function (res) {
      if (seq !== state.seq) { return; }
      var projects = res[0] || [];
      var statuses = (res[1] && res[1].projects) || [];
      var byId = {};
      for (var i = 0; i < statuses.length; i++) { byId[statuses[i].id] = statuses[i]; }
      var h = [];
      if (!projects.length) {
        h.push('<div class="empty card"><h2>还没有注册任何项目</h2><pre class="code-block">cambium scan &lt;根目录&gt;' + String.fromCharCode(10) + 'cambium add &lt;项目路径&gt;</pre></div>');
      } else {
        h.push('<div class="proj-grid">');
        for (var i = 0; i < projects.length; i++) {
          var p = projects[i];
          var s = byId[p.id] || {};
          h.push('<a class="proj-card" href="#/projects/' + encodeURIComponent(p.id) + '/status">');
          h.push('<div class="proj-top"><b>' + esc(p.name) + '</b>' + (p.kind === 'git' ? '<span class="chip">git</span>' : '<span class="chip gray">非 git</span>') + (p.disabled ? '<span class="chip amber">已停用</span>' : '') + '</div>');
          h.push('<div class="proj-path mono">' + esc(p.path) + '</div>');
          if (s.error) { h.push('<div class="proj-headline tone-red">读取失败：' + esc(s.error) + '</div>'); }
          else { h.push('<div class="proj-headline">' + esc(s.headline || '暂无进度记录') + '</div>'); }
          h.push('<div class="proj-meta">' + (s.currentBranch ? '<span>分支 ' + esc(s.currentBranch) + '</span>' : '') + (s.lastCommitAgo ? '<span>' + esc(s.lastCommitAgo) + '</span>' : '') + ((s.userDirtyCount || 0) > 0 ? '<span class="tone-amber">' + s.userDirtyCount + ' 处未提交</span>' : '') + '</div>');
          h.push('</a>');
        }
        h.push('</div>');
        h.push('<div class="hint">添加或扫描项目请用 CLI：<code>cambium scan &lt;根目录&gt;</code> 或 <code>cambium add &lt;路径&gt;</code>，然后点右上角「刷新」。</div>');
      }
      $('view').innerHTML = h.join('');
    }).catch(failView(seq));
  }

  // ------------------------------ 项目详情 ------------------------------

  function renderProjectDetail(seq, id, tab) {
    $('topExtra').innerHTML = '<a class="btn ghost" href="#/projects">返回项目列表</a>';
    $('view').innerHTML = '<div class="loading">加载中…</div>';
    api('/api/projects').then(function (projects) {
      if (seq !== state.seq) { return; }
      var p = null;
      for (var i = 0; i < projects.length; i++) { if (projects[i].id === id) { p = projects[i]; break; } }
      if (!p) {
        $('pageTitle').textContent = '项目';
        $('pageSub').textContent = '';
        $('view').innerHTML = '<div class="card"><div class="banner err">未找到项目：' + esc(id) + '</div><a class="btn" href="#/projects">返回项目列表</a></div>';
        return;
      }
      if (state.lastProjectId !== p.id) {
        state.lastProjectId = p.id;
        state.journalBranch = '';
        state.graphKind = 'index';
        state.graphConf = false;
        state.lastResult = null;
      }
      $('pageTitle').textContent = p.name;
      setSub(p.path + (p.remote ? ' · ' + p.remote : ''));
      var h = [];
      h.push('<div class="card detail-head"><div class="detail-title"><b>' + esc(p.name) + '</b>' + (p.kind === 'git' ? '<span class="chip">git</span>' : '<span class="chip gray">非 git</span>') + (p.disabled ? '<span class="chip amber">已停用</span>' : '') + '</div>');
      h.push('<div class="detail-meta"><span class="mono">' + esc(p.path) + '</span>' + (p.remote ? '<span class="mono">' + esc(p.remote) + '</span>' : '') + ((p.tags && p.tags.length) ? p.tags.map(function (t) { return '<span class="chip">' + esc(t) + '</span>'; }).join(' ') : '') + '</div>');
      h.push('<div class="tabs">');
      for (var i = 0; i < TABS.length; i++) {
        h.push('<a class="tab' + (TABS[i][0] === tab ? ' active' : '') + '" href="#/projects/' + encodeURIComponent(p.id) + '/' + TABS[i][0] + '">' + TABS[i][1] + '</a>');
      }
      h.push('</div></div>');
      h.push('<div id="tabBody"><div class="loading">加载中…</div></div>');
      $('view').innerHTML = h.join('');
      loadProjectTab(seq, p, tab);
    }).catch(failView(seq));
  }

  function loadProjectTab(seq, p, tab) {
    if (tab === 'milestones') { loadMilestonesTab(seq, p); return; }
    if (tab === 'journal') { loadJournalTab(seq, p); return; }
    if (tab === 'docs') { loadDocsTab(seq, p); return; }
    if (tab === 'commits') { loadCommitsTab(seq, p); return; }
    if (tab === 'graph') { loadGraphTab(seq, p); return; }
    if (tab === 'actions') { loadActionsTab(seq, p); return; }
    loadStatusTab(seq, p);
  }

  function kvRow(h, k, v) {
    h.push('<div class="kv-row"><span>' + esc(k) + '</span><div>' + v + '</div></div>');
  }

  function loadStatusTab(seq, p) {
    api('/api/status?project=' + encodeURIComponent(p.id)).then(function (env) {
      if (seq !== state.seq) { return; }
      var s = (env.projects || [])[0];
      if (!s) { $('tabBody').innerHTML = '<div class="card"><div class="muted">状态为空。</div></div>'; return; }
      if (s.error) { $('tabBody').innerHTML = '<div class="card"><div class="banner err">读取失败：' + esc(s.error) + '</div></div>'; return; }
      var h = [];
      h.push('<div class="card"><div class="headline">' + esc(s.headline || '') + '</div>');
      if (s.overall && s.overall.summary) { h.push('<div class="overall">' + esc(s.overall.summary) + '</div>'); }
      if (s.overall && s.overall.notes && s.overall.notes.length) {
        h.push('<ul class="notes">');
        for (var i = 0; i < s.overall.notes.length; i++) { h.push('<li>' + esc(s.overall.notes[i]) + '</li>'); }
        h.push('</ul>');
      }
      if (s.warnings && s.warnings.length) {
        for (var i = 0; i < s.warnings.length; i++) { h.push('<div class="banner warn">' + esc(s.warnings[i]) + '</div>'); }
      }
      if (s.untrackedError) { h.push('<div class="banner warn">未跟踪文件数读不出来：' + esc(s.untrackedError) + '</div>'); }
      if (s.journalUnparsableLines > 0) { h.push('<div class="banner warn">进度日志有 ' + s.journalUnparsableLines + ' 行无法解析，已跳过。</div>'); }
      h.push('<div class="kv">');
      kvRow(h, '当前分支', esc(s.currentBranch || '—'));
      kvRow(h, '默认分支', esc(s.defaultBranch || '—'));
      var dirty = s.dirty || {};
      var dirtyText;
      if (dirty && dirty.ok === false) { dirtyText = '读不出来'; }
      else if (dirty && dirty.clean) { dirtyText = '干净'; }
      else { dirtyText = (dirty.total || 0) + ' 处改动（暂存 ' + (dirty.staged || 0) + ' · 修改 ' + (dirty.modified || 0) + ' · 未跟踪 ' + (dirty.untracked || 0) + ' · 冲突 ' + (dirty.conflicts || 0) + '）'; }
      kvRow(h, '工作区', dirtyText + ((s.userDirtyCount || 0) > 0 ? ' · 用户改动 ' + s.userDirtyCount : '') + ((s.stashCount || 0) > 0 ? ' · stash ' + s.stashCount : ''));
      kvRow(h, '提交', fmtNum(s.commitCount || 0) + ' 个' + (s.lastCommitAgo ? ' · 最近 ' + esc(s.lastCommitAgo) : ''));
      var pr = s.progress || {};
      kvRow(h, '进度更新', (pr.lastUpdateAt ? esc(fmtTime(pr.lastUpdateAt)) : '从未') + ' · 深度更新 ' + (pr.lastDeepAt ? esc(fmtTime(pr.lastDeepAt)) : '从未'));
      kvRow(h, '分支', (s.branches || []).length + ' 个已追踪' + ((typeof s.repoBranchCount === 'number' && s.repoBranchCount >= 0) ? '（仓库共 ' + s.repoBranchCount + ' 个）' : ''));
      var docsMeta = s.docs || [];
      if (docsMeta.length) {
        var dparts = [];
        for (var i = 0; i < docsMeta.length; i++) { dparts.push(esc(docsMeta[i].file) + (docsMeta[i].exists ? '' : '（缺）')); }
        kvRow(h, '文档', dparts.join(' · '));
      }
      h.push('</div></div>');

      h.push('<div class="card"><div class="card-head"><h2>分支进度</h2><span class="muted">' + (s.branches || []).length + ' 个已追踪分支</span></div>');
      if (!(s.branches || []).length) {
        h.push('<div class="muted">暂无进度记录。可到「操作」页执行浅更新或记录快照。</div>');
      } else {
        h.push('<div class="table-wrap"><table class="table"><thead><tr><th>分支</th><th>状态</th><th>HEAD</th><th>最近提交</th><th>摘要</th></tr></thead><tbody>');
        for (var i = 0; i < s.branches.length; i++) {
          var b = s.branches[i];
          var flags = [];
          if (b.isCurrent) { flags.push('<span class="chip blue">当前</span>'); }
          if (b.isDefault) { flags.push('<span class="chip">默认</span>'); }
          if (b.aheadOfDefault > 0 && !b.isDefault) { flags.push('<span class="chip green">+' + b.aheadOfDefault + '</span>'); }
          if (b.pendingCommits > 0) { flags.push('<span class="chip amber">' + b.pendingCommits + ' 待记录</span>'); }
          if (b.merged) { flags.push('<span class="chip">已合入</span>'); }
          var stCls = b.status === 'active' ? 'green' : (b.status === 'stale' ? 'amber' : '');
          h.push('<tr><td><b>' + esc(b.name) + '</b> ' + flags.join(' ') + '</td><td><span class="chip ' + stCls + '">' + esc(b.statusLabel || b.status || '—') + '</span></td><td class="mono">' + esc(b.headShort || '—') + '</td><td>' + esc(b.headAgo || '—') + '</td><td class="wrap">' + esc(b.summary || '') + '</td></tr>');
        }
        h.push('</tbody></table></div>');
      }
      h.push('</div>');
      $('tabBody').innerHTML = h.join('');
    }).catch(tabFail(seq));
  }

  function msBtn(projectId, name, op, label, cls) {
    return '<button class="btn small' + (cls ? ' ' + cls : '') + '" data-act="ms" data-op="' + op + '" data-name="' + esc(name) + '">' + label + '</button>';
  }

  function loadMilestonesTab(seq, p) {
    api('/api/milestones?project=' + encodeURIComponent(p.id)).then(function (env) {
      if (seq !== state.seq) { return; }
      var list = env.milestones || [];
      var h = [];
      if (env.storeHealth && env.storeHealth !== 'ok') {
        h.push('<div class="banner err">milestones.json 读不出来（已保留 .corrupt 副本）；写操作会被拒绝。</div>');
      }
      if ((env.excludedDisabled || 0) > 0) { h.push('<div class="banner info">' + env.excludedDisabled + ' 条里程碑属于已停用项目，未列出。</div>'); }
      var orphans = env.orphaned || [];
      if (orphans.length) {
        var onames = orphans.map(function (m) { return esc(m.name) + '（' + esc(m.projectId) + '）'; }).join('、');
        h.push('<div class="banner warn">' + orphans.length + ' 条里程碑指向已取消注册的项目：' + onames + '。重新注册同一路径即可恢复显示。</div>');
      }
      h.push('<div class="card"><div class="card-head"><h2>新增里程碑</h2></div>');
      h.push('<form id="msAddForm" class="form-grid">');
      h.push('<label>名称 <input id="msName" type="text" required placeholder="例如 v1.0 发布"></label>');
      h.push('<label>标签 <input id="msTag" type="text" placeholder="可选：同名 git tag 达成后自动完成"></label>');
      h.push('<label>目标日期 <input id="msDate" type="date"></label>');
      h.push('<label class="wide">描述 <input id="msDesc" type="text" placeholder="可选"></label>');
      h.push('<div class="form-actions"><button class="btn primary" type="submit">添加里程碑</button></div>');
      h.push('</form></div>');
      h.push('<div class="card"><div class="card-head"><h2>里程碑</h2><span class="muted">' + list.length + ' 条</span></div>');
      if (!list.length) {
        h.push('<div class="muted">这个项目还没有里程碑。</div>');
      } else {
        h.push('<div class="ms-list">');
        for (var i = 0; i < list.length; i++) {
          var m = list[i];
          h.push('<div class="ms-item"><div class="ms-main"><div class="ms-title"><b>' + esc(m.name) + '</b> ' + msChip(m.status) + (m.tag ? ' <span class="chip' + (m.tagReached ? ' green' : '') + '">tag ' + esc(m.tag) + (m.tagReached ? ' 已达成' : '') + '</span>' : '') + '</div>');
          if (m.description) { h.push('<div class="ms-desc">' + esc(m.description) + '</div>'); }
          h.push('<div class="ms-meta">' + esc(milestoneWhen(m)) + '</div>');
          if (m.unverifiedReason) { h.push('<div class="ms-meta tone-amber">' + esc(m.unverifiedReason) + '</div>'); }
          h.push('</div><div class="ms-actions">');
          if (m.status === 'open') {
            h.push(msBtn(p.id, m.name, 'done', '完成'));
            h.push(msBtn(p.id, m.name, 'drop', '放弃'));
          } else {
            h.push(msBtn(p.id, m.name, 'reopen', '重开'));
          }
          h.push(msBtn(p.id, m.name, 'remove', '删除', 'danger'));
          h.push('</div></div>');
        }
        h.push('</div>');
      }
      h.push('</div>');
      $('tabBody').innerHTML = h.join('');
      var form = $('msAddForm');
      if (form) {
        form.addEventListener('submit', function (ev) {
          ev.preventDefault();
          var name = $('msName').value.trim();
          if (!name) { return; }
          var btn = form.querySelector('button[type=submit]');
          runAction(btn, function () {
            return api('/api/milestones', { method: 'POST', body: { action: 'add', project: p.id, name: name, tag: $('msTag').value.trim(), targetDate: $('msDate').value, description: $('msDesc').value.trim() } }).then(function (res) {
              toast(res.created ? 'ok' : 'warn', res.created ? ('已添加里程碑「' + name + '」') : ('里程碑「' + name + '」已存在'));
              render();
            });
          });
        });
      }
    }).catch(tabFail(seq));
  }

  function loadJournalTab(seq, p) {
    var branch = state.journalBranch || '';
    var limit = state.journalLimit || 20;
    var url = '/api/journal?project=' + encodeURIComponent(p.id) + '&limit=' + limit + (branch ? '&branch=' + encodeURIComponent(branch) : '');
    api(url).then(function (env) {
      if (seq !== state.seq) { return; }
      var entries = env.entries || [];
      var h = [];
      h.push('<div class="card toolbar"><div class="filters"><label>分支 <input id="jrBranch" type="text" value="' + esc(branch) + '" placeholder="全部"></label><label>条数 <select id="jrLimit">' + [20, 50, 100, 200].map(function (n) { return '<option value="' + n + '"' + (n === limit ? ' selected' : '') + '>' + n + '</option>'; }).join('') + '</select></label><button class="btn" data-act="journal-apply">查询</button></div><span class="muted">生效 limit ' + env.limit + ' · 项目数 ' + env.projects + '</span></div>');
      if (env.windowExhausted) { h.push('<div class="banner info">以上是最近 ' + env.limit + ' 条，更早处还有记录（把条数调大或去掉分支过滤可查看更多）。</div>'); }
      if (env.unparsableLines > 0) { h.push('<div class="banner warn">有 ' + env.unparsableLines + ' 行进度日志无法解析，已跳过。</div>'); }
      var bwe = env.branchWindowExhausted || {};
      var keys = Object.keys(bwe);
      for (var i = 0; i < keys.length; i++) {
        h.push('<div class="banner info">' + esc(keys[i]) + '：' + (bwe[keys[i]] === 'none-in-window' ? '最近窗口里没有该分支的记录（更早处可能有）' : '窗口已满，更早处还有记录') + '</div>');
      }
      if (!entries.length) {
        h.push('<div class="card"><div class="muted">暂无进度日志。</div></div>');
      } else {
        h.push('<div class="timeline">');
        for (var i = 0; i < entries.length; i++) {
          var e = entries[i];
          h.push('<div class="tl-item card"><div class="tl-head"><span class="mono">' + esc(fmtTime(e.at)) + '</span><span class="chip">' + esc(modeLabel(e.mode)) + '</span>');
          if (e.branch) { h.push('<span class="chip blue">' + esc(e.branch) + '</span>'); }
          if (e.source) { h.push('<span class="chip gray">' + esc(e.source) + '</span>'); }
          if (e.providerLabel) { h.push('<span class="muted">摘要来源：' + esc(e.providerLabel) + '</span>'); }
          h.push('</div>');
          if (e.commitCount > 0) { h.push('<div class="tl-meta">涉及 ' + e.commitCount + ' 个提交</div>'); }
          if (e.summary) { h.push('<div class="tl-summary">' + esc(e.summary) + '</div>'); }
          var hl = e.highlights || [];
          if (hl.length) { h.push('<ul class="notes">' + hl.map(function (x) { return '<li>' + esc(x) + '</li>'; }).join('') + '</ul>'); }
          if (e.docs && e.docs.length) { h.push('<div class="tl-meta">文档：' + e.docs.map(function (d) { return '<span class="chip">' + esc(d) + '</span>'; }).join(' ') + '</div>'); }
          h.push('</div>');
        }
        h.push('</div>');
      }
      $('tabBody').innerHTML = h.join('');
    }).catch(tabFail(seq));
  }

  function loadDocsTab(seq, p) {
    api('/api/docs?project=' + encodeURIComponent(p.id)).then(function (env) {
      if (seq !== state.seq) { return; }
      var h = [];
      var bad = env.unreadable || [];
      for (var i = 0; i < bad.length; i++) {
        h.push('<div class="banner warn">' + esc(bad[i].project) + '：读不出来 ' + esc(bad[i].unreadable) + '</div>');
      }
      var docs = env.docs || [];
      if (!docs.length) {
        h.push('<div class="card"><div class="muted">这个项目没有可读文档（README / AGENTS / CLAUDE）。</div></div>');
      }
      for (var i = 0; i < docs.length; i++) {
        var d = docs[i];
        h.push('<div class="card"><div class="card-head"><h2>' + esc(d.file) + '</h2><span class="muted">' + (d.content ? d.content.length + ' 字符' : '空文件') + '</span></div><pre class="doc-pre">' + esc(d.content || '') + '</pre></div>');
      }
      $('tabBody').innerHTML = h.join('');
    }).catch(tabFail(seq));
  }

  function loadCommitsTab(seq, p) {
    var limit = state.gitLimit || 50;
    api('/api/git/log?project=' + encodeURIComponent(p.id) + '&limit=' + limit).then(function (env) {
      if (seq !== state.seq) { return; }
      var h = [];
      if (!env.ok) {
        h.push('<div class="card"><div class="banner err">' + esc(env.project || p.name) + '：不是可读的 git 仓库</div></div>');
        $('tabBody').innerHTML = h.join('');
        return;
      }
      h.push('<div class="card toolbar"><div class="filters"><label>条数 <select id="glLimit">' + [50, 100, 200].map(function (n) { return '<option value="' + n + '"' + (n === limit ? ' selected' : '') + '>' + n + '</option>'; }).join('') + '</select></label></div><span class="muted">当前分支 ' + esc(env.branch || '—') + '</span></div>');
      var branches = env.branches || [];
      if (branches.length) {
        h.push('<div class="card"><div class="card-head"><h2>分支</h2></div><div class="chips">' + branches.map(function (b) { return '<span class="chip' + (b.current ? ' blue' : '') + '">' + esc(b.name) + ' <span class="mono">' + esc(b.head || '') + '</span>' + (b.current ? ' · 当前' : '') + '</span>'; }).join('') + '</div></div>');
      }
      var commits = env.commits || [];
      h.push('<div class="card"><div class="card-head"><h2>提交历史</h2><span class="muted">' + commits.length + ' 条' + (env.truncated ? '（还有更早的，未显示）' : '') + '</span></div>');
      if (!commits.length) {
        h.push('<div class="muted">仓库还没有提交。</div>');
      } else {
        h.push('<div class="commits">');
        for (var i = 0; i < commits.length; i++) {
          var c = commits[i];
          var refs = (c.refs || []).map(function (r) { return '<span class="chip">' + esc(r) + '</span>'; }).join(' ');
          h.push('<div class="commit"><span class="sha mono">' + esc(c.short) + '</span><div class="commit-main"><div class="commit-subject">' + esc(c.subject) + '</div><div class="commit-meta">' + esc(c.author) + ' · ' + esc(fmtTime(c.date)) + (refs ? ' · ' + refs : '') + '</div></div></div>');
        }
        h.push('</div>');
      }
      h.push('</div>');
      $('tabBody').innerHTML = h.join('');
    }).catch(tabFail(seq));
  }

  function renderResultCard(title, data) {
    var ok = true;
    if (data && data.ok === false) { ok = false; }
    if (data && (data.code || data.error) && data.ok !== true) { ok = false; }
    return '<div class="card result-card"><div class="card-head"><h2>' + esc(title) + '</h2><span class="chip ' + (ok ? 'green' : 'red') + '">' + (ok ? '成功' : '失败') + '</span></div><pre class="code-block">' + esc(JSON.stringify(data, null, 2)) + '</pre></div>';
  }

  function loadGraphTab(seq, p) {
    Promise.all([
      api('/api/render/check?project=' + encodeURIComponent(p.id) + '&kind=index'),
      api('/api/render/check?project=' + encodeURIComponent(p.id) + '&kind=arch')
    ]).then(function (res) {
      if (seq !== state.seq) { return; }
      if (state.graphKind !== 'arch') { state.graphKind = 'index'; }
      var kind = state.graphKind;
      var chk = kind === 'arch' ? res[1] : res[0];
      var h = [];
      h.push('<div class="card"><div class="card-head"><h2>图谱</h2><span class="muted">两张独立交付物：代码图谱（index）与架构图谱（arch）</span></div>');
      h.push('<div class="graph-bar"><div class="seg"><button class="btn small' + (kind === 'index' ? ' primary' : '') + '" data-act="graph-kind" data-kind="index">代码图谱</button><button class="btn small' + (kind === 'arch' ? ' primary' : '') + '" data-act="graph-kind" data-kind="arch">架构图谱</button></div>');
      h.push('<div class="graph-actions">');
      if (kind === 'index') {
        h.push('<label class="check"><input type="checkbox" id="graphConf"' + (state.graphConf ? ' checked' : '') + '> 叠加置信度快照</label>');
      }
      h.push('<button class="btn primary" data-act="graph-gen">' + (chk && chk.exists ? '重新生成（force）' : '生成图谱') + '</button>');
      if (chk && chk.exists) {
        h.push('<a class="btn ghost" target="_blank" rel="noopener" href="/api/graph?project=' + encodeURIComponent(p.id) + '&kind=' + kind + '&t=' + Date.now() + '">新窗口打开</a>');
      }
      h.push('</div></div>');
      h.push('<div class="graph-status">' + ((chk && chk.exists) ? '<span class="chip green">已生成</span> <span class="mono muted">' + esc(chk.path) + '</span>' : '<span class="chip amber">尚未生成</span> <span class="muted">点「生成图谱」（大仓库可能要几十秒）</span>') + '</div>');
      h.push('</div>');
      if (state.lastResult && state.lastResult.kind === 'graph') {
        h.push(renderResultCard(state.lastResult.title, state.lastResult.data));
      }
      if (chk && chk.exists) {
        h.push('<div class="iframe-wrap"><iframe title="图谱" src="/api/graph?project=' + encodeURIComponent(p.id) + '&kind=' + kind + '&t=' + Date.now() + '"></iframe></div>');
      } else {
        h.push('<div class="empty card"><p>' + (kind === 'arch' ? '架构图谱尚未生成。' : '代码图谱尚未生成。') + '点上方按钮生成，或运行 CLI：</p><pre class="code-block">' + (kind === 'arch' ? 'cambium render arch ' + esc(p.name) : 'cambium render index --confidence ' + esc(p.name)) + '</pre></div>');
      }
      $('tabBody').innerHTML = h.join('');
    }).catch(tabFail(seq));
  }

  function loadActionsTab(seq, p) {
    if (seq !== state.seq) { return; }
    var h = [];
    h.push('<div class="action-grid">');
    h.push('<div class="card"><div class="card-head"><h2>浅更新</h2></div><p class="muted">git pull --ff-only + 记录各分支进度快照。不改文档。</p><label class="check"><input type="checkbox" id="upDry"> 演练（dry-run，不写入）</label><button class="btn primary" data-act="act-update">执行浅更新</button></div>');
    h.push('<div class="card"><div class="card-head"><h2>深度更新</h2></div><p class="muted">重写 README / AGENTS / CLAUDE 的托管区域（用户手写内容不动，改前留备份）。</p><div class="filters"><label>范围 <select id="deepScope"><option value="all">all（README + AGENTS）</option><option value="readme">readme</option><option value="agent">agent</option></select></label></div><label class="check"><input type="checkbox" id="deepDry"> 演练（dry-run）</label><button class="btn primary" data-act="act-deep">执行深度更新</button></div>');
    h.push('<div class="card"><div class="card-head"><h2>记录进度快照</h2></div><p class="muted">只记进度日志（track），不拉取、不动文档。</p><button class="btn" data-act="act-track">记录快照</button></div>');
    h.push('<div class="card"><div class="card-head"><h2>Git 操作</h2></div><div class="filters"><label>操作 <select id="gitOp"><option value="status">status</option><option value="pull">pull</option><option value="push">push</option><option value="fetch">fetch</option><option value="commit">commit</option><option value="stash">stash</option><option value="unstash">unstash（stash pop）</option></select></label><label>提交信息 <input id="gitMsg" type="text" placeholder="仅 commit 使用"></label></div><button class="btn" data-act="act-git">执行 Git 操作</button></div>');
    h.push('</div>');
    if (state.lastResult) {
      h.push(renderResultCard(state.lastResult.title, state.lastResult.data));
    }
    $('tabBody').innerHTML = h.join('');
  }

  // ------------------------------ 速度 ------------------------------

  function velStat(label, value, note) {
    return '<div class="vel-stat"><div class="stat-label">' + label + '</div><div class="vel-val">' + value + '</div><div class="vel-note">' + note + '</div></div>';
  }

  function velocityCard(r) {
    if (r.ok === false) {
      return '<div class="card"><div class="card-head"><h2>' + esc(r.project || '?') + '</h2><span class="chip red">读不出来</span></div><div class="banner err">' + esc(r.error || '无法读取 git 历史') + '</div></div>';
    }
    var h = [];
    h.push('<div class="card vel-card"><div class="card-head"><h2>' + esc(r.project || '') + '</h2><span class="muted">' + (r.branch ? '分支 ' + esc(r.branch) + ' · ' : '') + '近 ' + r.windowWeeks + ' 周 · 今天 ' + esc(r.today || '') + '</span></div>');
    h.push('<div class="vel-stats">');
    h.push(velStat('近 7 天', fmtNum(r.commits7d), '前 7 天 ' + fmtNum(r.prev7d) + ' · 变化 ' + signed(r.change7d) + ' ' + trendChip(r.trend7d)));
    h.push(velStat('近 28 天', fmtNum(r.commits28d), '前 28 天 ' + fmtNum(r.prev28d) + ' · 变化 ' + signed(r.change28d) + ' ' + trendChip(r.trend28d)));
    h.push(velStat('周均', fmt1(r.perWeek), '只用完整周算 · 月均 ' + fmt1(r.perMonth)));
    h.push(velStat('活跃天数', fmtNum(r.activeDays28d) + ' / 28', '近 28 天有提交的日子'));
    h.push('</div>');
    var ws = r.weeks || [];
    var max = 0;
    for (var i = 0; i < ws.length; i++) { if (ws[i].commits > max) { max = ws[i].commits; } }
    h.push('<div class="chart-wrap"><div class="chart">');
    for (var i = 0; i < ws.length; i++) {
      var w = ws[i];
      var pct = max > 0 ? Math.round((w.commits / max) * 100) : 0;
      if (w.commits > 0 && pct < 6) { pct = 6; }
      var tip = w.key + '（' + w.start + ' ~ ' + w.end + '）· ' + w.commits + ' 提交' + (w.partial ? ' · 本周未完' : '');
      h.push('<div class="bar-col" title="' + esc(tip) + '"><div class="bar-val">' + (w.commits > 0 ? w.commits : '') + '</div><div class="bar' + (w.partial ? ' partial' : '') + '" style="height:' + pct + '%"></div><div class="bar-lab">' + esc(shortWeek(w.key)) + '</div></div>');
    }
    h.push('</div><div class="chart-note">' + (max === 0 ? '窗口内没有提交' : '最高 ' + max + ' 提交；斜纹柱 = 本周期未完（partial），不与完整周直接比') + '</div></div>');
    var ms = r.months || [];
    if (ms.length) {
      h.push('<div class="months">' + ms.map(function (m) { return '<span class="chip' + (m.partial ? ' amber' : '') + '">' + esc(m.key) + ' · ' + m.commits + (m.partial ? '（未完）' : '') + '</span>'; }).join('') + '</div>');
    }
    if (r.truncated) {
      h.push('<div class="banner warn">git 历史扫描触顶：只扫了 ' + fmtNum(r.scanned) + ' / ' + fmtNum(r.scanLimit) + ' 个提交，更早的提交未计入。</div>');
    }
    if (r.outsideWindow > 0) {
      h.push('<div class="chart-note">窗口外提交 ' + fmtNum(r.outsideWindow) + ' 个（未计入统计）。</div>');
    }
    h.push('</div>');
    return h.join('');
  }

  function renderVelocity(seq) {
    setSub('提交速率：ISO 周 / 自然月 / 近 28 天');
    $('topExtra').innerHTML = '<label class="inline-field">窗口 <select id="velWeeks">' + [8, 12, 26, 52].map(function (n) { return '<option value="' + n + '"' + (n === state.weeks ? ' selected' : '') + '>' + n + ' 周</option>'; }).join('') + '</select></label>';
    var vw = $('velWeeks');
    if (vw) {
      vw.addEventListener('change', function () {
        state.weeks = parseInt(vw.value, 10) || 12;
        render();
      });
    }
    $('view').innerHTML = '<div class="loading">加载中…</div>';
    api('/api/velocity?weeks=' + state.weeks).then(function (resp) {
      if (seq !== state.seq) { return; }
      var list = (resp && resp.results) ? resp.results : (resp ? [resp] : []);
      var h = [];
      if (!list.length) {
        h.push('<div class="empty card">还没有可统计的项目。</div>');
      }
      for (var i = 0; i < list.length; i++) { h.push(velocityCard(list[i])); }
      $('view').innerHTML = h.join('');
    }).catch(failView(seq));
  }

  // ------------------------------ 事件（委托在 #view 上） ------------------------------

  $('view').addEventListener('click', function (ev) {
    var el = ev.target.closest ? ev.target.closest('[data-act]') : null;
    if (!el) { return; }
    var act = el.getAttribute('data-act');
    if (act === 'retry') {
      render();
      return;
    }
    if (act === 'journal-apply') {
      var br = $('jrBranch');
      var lim = $('jrLimit');
      state.journalBranch = br ? br.value.trim() : '';
      state.journalLimit = lim ? (parseInt(lim.value, 10) || 20) : 20;
      render();
      return;
    }
    if (act === 'ms') {
      var op = el.getAttribute('data-op');
      var name = el.getAttribute('data-name');
      var pid = state.route.id;
      if (!pid) { return; }
      if (op === 'remove' && !window.confirm('删除里程碑「' + name + '」？此操作不可撤销。')) { return; }
      runAction(el, function () {
        return api('/api/milestones', { method: 'POST', body: { action: op, project: pid, name: name } }).then(function (res) {
          if (op === 'done' || op === 'drop' || op === 'reopen') {
            if (res.applied === false) {
              toast('warn', '已写入 ' + res.requested + '，但实际生效状态是 ' + res.status + '（同名或绑定 tag 已达成规则）');
            } else {
              toast('ok', '里程碑「' + name + '」→ ' + res.status);
            }
          } else if (op === 'remove') {
            toast('ok', '已删除里程碑「' + name + '」');
          }
          render();
        });
      });
      return;
    }
    if (act === 'graph-kind') {
      state.graphKind = el.getAttribute('data-kind') === 'arch' ? 'arch' : 'index';
      state.lastResult = null;
      render();
      return;
    }
    if (act === 'graph-gen') {
      var gpid = state.route.id;
      var kind = state.graphKind;
      var confEl = $('graphConf');
      var conf = confEl ? !!confEl.checked : false;
      state.graphConf = conf;
      runAction(el, function () {
        return api('/api/render', { method: 'POST', body: { project: gpid, kind: kind, force: true, confidence: conf } }).then(function (res) {
          var label = kind === 'arch' ? '架构图谱' : '代码图谱';
          state.lastResult = { kind: 'graph', title: label + '已生成', data: res };
          toast('ok', label + (res.reused ? '已复用（无变化）' : '已生成'));
          render();
        });
      });
      return;
    }
    if (act === 'act-update') {
      var dry = $('upDry') ? $('upDry').checked : false;
      runAction(el, function () {
        return api('/api/update', { method: 'POST', body: { project: state.route.id, dryRun: dry } }).then(function (res) {
          state.lastResult = { kind: 'action', title: '浅更新结果', data: res };
          toast(res.ok ? 'ok' : 'err', res.ok ? ('浅更新完成 · ' + res.commitCount + ' 个新提交' + (res.branchCount != null ? ' · ' + res.branchCount + ' 个分支' : '')) : '浅更新失败');
          render();
        });
      });
      return;
    }
    if (act === 'act-deep') {
      var scopeEl = $('deepScope');
      var ddry = $('deepDry') ? $('deepDry').checked : false;
      runAction(el, function () {
        return api('/api/deep', { method: 'POST', body: { project: state.route.id, scope: scopeEl ? scopeEl.value : 'all', dryRun: ddry } }).then(function (res) {
          state.lastResult = { kind: 'action', title: '深度更新结果', data: res };
          toast(res.ok ? 'ok' : 'err', res.ok ? '深度更新完成' : '深度更新失败');
          render();
        });
      });
      return;
    }
    if (act === 'act-track') {
      runAction(el, function () {
        return api('/api/track', { method: 'POST', body: { project: state.route.id } }).then(function (res) {
          state.lastResult = { kind: 'action', title: '快照结果', data: res };
          toast(res.ok ? 'ok' : 'err', res.ok ? ('已记录快照 · ' + res.commitCount + ' 个提交') : '快照失败');
          render();
        });
      });
      return;
    }
    if (act === 'act-git') {
      var opEl = $('gitOp');
      var msgEl = $('gitMsg');
      var gop = opEl ? opEl.value : '';
      var msg = msgEl ? msgEl.value : '';
      if (gop === 'commit' && !msg.trim()) {
        toast('err', 'commit 需要填写提交信息');
        return;
      }
      if (gop === 'push' && !window.confirm('确认执行 git push？（只推当前分支）')) { return; }
      runAction(el, function () {
        return api('/api/git', { method: 'POST', body: { project: state.route.id, op: gop, message: msg } }).then(function (res) {
          state.lastResult = { kind: 'action', title: 'git ' + gop + ' 结果', data: res };
          toast(res.ok ? 'ok' : 'err', res.ok ? ('git ' + gop + ' 完成') : ('git ' + gop + ' 失败'));
          render();
        });
      });
      return;
    }
  });

  $('view').addEventListener('change', function (ev) {
    var el = ev.target;
    if (el && el.id === 'glLimit') {
      state.gitLimit = parseInt(el.value, 10) || 50;
      render();
    }
  });

  $('refreshBtn').addEventListener('click', function () {
    loadHealth().catch(function () {});
    render();
  });
  window.addEventListener('hashchange', render);

  loadHealth().then(function () { render(); }).catch(function () { render(); });
})();
"""
}
