///|
/// Static, offline document. The browser can select, filter or print existing
/// evidence but cannot change decisions or execute rule data.
fn review_document(panels : Array[String]) -> String {
  let switcher = if panels.length() == 2 {
    let buttons =
      $|<nav aria-label="示例状态"><button>修复前</button><button>修复后</button></nav>
    buttons
  } else {
    ""
  }
  let html =
    $|<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
    $|<meta name="viewport" content="width=device-width, initial-scale=1">
    $|<meta http-equiv="Content-Security-Policy" content="default-src 'none'; base-uri 'none'; form-action 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
    $|<title>SievePath · 发布清单检查</title><style>
    $|*{box-sizing:border-box}
    $|:root{color-scheme:light;--ink:#132c31;--faded:#52676e;--line:#dbe4e3;--teal:#006c61;--mint:#e5f5ef;--red:#ad3830;--rose:#ffede8;--gold:#91530c;--sand:#fff1d7}
    $|body{margin:0;background:#f4f7f6;color:var(--ink);font:15px/1.55 system-ui,"Microsoft YaHei",sans-serif}
    $|main,header,footer{max-width:1152px;margin:auto;padding:0 28px}
    $|header,.between,.status,.legend,.filters,.tools,.issue,nav,footer,.brand,.actions{display:flex;align-items:center}
    $|header,.between,footer{justify-content:space-between}
    $|header{min-height:90px;gap:16px;flex-wrap:wrap}
    $|.brand{font-size:22px;font-weight:760;letter-spacing:-.9px;gap:10px}
    $|.brand svg{width:34px;height:34px}
    $|.brand span{color:var(--faded);border-left:1px solid #cad6d5;margin-left:7px;padding-left:17px;font-size:14px;letter-spacing:1px;font-weight:500}
    $|.actions{gap:14px}button,input{color:inherit;font:inherit;border:0;border-radius:8px;background:none}
    $|button{cursor:pointer;font-weight:600;transition:background .15s}button:hover{background:#edf4f1}
    $|button:focus-visible,input:focus-visible{outline:3px solid #369c91;outline-offset:1px}
    $|button[aria-pressed=true]{color:var(--teal);background:var(--mint)}
    $|nav{padding:4px;background:#e5ecea;border-radius:10px}
    $|nav button{padding:6px 18px;font-size:14px;color:var(--faded)}
    $|nav button[aria-pressed=true]{background:var(--teal);color:white;box-shadow:0 1px 4px #18373318}
    $|.print{border:1px solid #cbd9d7;background:white;height:40px;padding:0 14px;font-size:14px}
    $|.print svg{width:16px;vertical-align:middle;margin-right:7px}
    $|.summary,.work,.changes,.success{border:1px solid var(--line);box-shadow:0 3px 12px #173c3c04;border-radius:16px;background:white}
    $|.summary{display:grid;grid-template-columns:1.55fr .8fr .8fr 2fr;align-items:center;gap:10px;padding:29px 32px;margin-bottom:22px}
    $|.summary>div+div{padding-left:clamp(16px,3vw,44px);border-left:1px solid var(--line)}
    $|.status{gap:16px}.status i{display:grid;place-items:center;border-radius:50%;width:46px;height:46px;font:700 26px/1 system-ui;color:var(--red);background:var(--rose);box-shadow:0 0 0 5px #fff6f3}
    $|.ok .status i{background:var(--mint);color:var(--teal);box-shadow:0 0 0 5px #f2fbf7}
    $|h1,h2,h3,p{margin:0}h1{font-size:24px;letter-spacing:-.7px}h2{font-size:18px}
    $|small,p,footer{color:var(--faded);font-size:14px}.metric strong{display:block;font-size:32px;font-weight:650;line-height:1.25;font-variant-numeric:tabular-nums}
    $|.track{height:10px;border-radius:4px;overflow:hidden;background:#d1dedd;margin:11px 0 8px}.track div{height:100%;background:#168375}
    $|.legend{font-size:13px;color:var(--faded)}.legend b{color:var(--ink);margin-left:4px}
    $|.legend span:before{content:"";display:inline-block;width:9px;height:9px;background:#168375;border-radius:2px;margin-right:7px}
    $|.legend span+span:before{background:#c5d4d3}
    $|.work,.changes{display:grid;grid-template-columns:41% 59%;overflow:hidden}
    $|.index,.changes>div:first-child{border-right:1px solid var(--line)}
    $|.index{padding:24px 0 16px}.index .between{padding:0 24px 16px}.count{font-size:13px}
    $|.tools{padding:0 24px 16px;gap:9px;flex-wrap:wrap}
    $|input{flex:1;min-width:140px;width:100%;height:36px;background:#f8fafa;border:1px solid var(--line);padding:0 10px;font-size:13px}
    $|input::placeholder{color:#64777b}
    $|.filters{gap:2px}.filters button{font-size:13px;padding:6px 9px;color:var(--faded)}
    $|.filters button[aria-pressed=true]{color:var(--teal)}
    $|.rows{max-height:440px;overflow:auto}.issue{padding:17px 23px;gap:14px;width:100%;border-top:1px solid #e7eeec;border-radius:0;text-align:left}
    $|.issue[aria-pressed=true]{box-shadow:inset 4px 0 var(--teal);background:#eef8f5}
    $|.tag{color:var(--gold);background:var(--sand);font-size:12px;border-radius:5px;padding:4px 9px;white-space:nowrap}
    $|.ban .tag{background:var(--rose);color:var(--red)}
    $|.path{flex:1;min-width:0}.path small{display:block;font-size:13px;font-weight:400;margin-top:3px}.arrow{font-size:21px;color:#77918f}
    $|code,pre{font-family:"Cascadia Mono",Consolas,monospace;white-space:pre-wrap;overflow-wrap:anywhere;unicode-bidi:isolate}
    $|.detail,.index,.summary>div,.changes>div{min-width:0}
    $|.detail,.success,.changes>div{padding:26px 32px 28px}
    $|.eyebrow{font-size:13px;font-weight:600;letter-spacing:1.5px;color:var(--teal)}
    $|h3{font-size:22px;margin:4px 0 17px}
    $|ol{padding:0;list-style:none;counter-reset:item;margin:0}
    $|li{position:relative;counter-increment:item;padding:0 0 18px 38px;font-size:14px}
    $|li:before{position:absolute;content:counter(item);left:0;top:0;width:23px;height:23px;display:grid;place-items:center;color:var(--teal);background:var(--mint);border-radius:50%;font:bold 12px system-ui}
    $|li:not(:last-child):after{content:"";position:absolute;width:1px;background:#cfdfda;left:11px;top:25px;bottom:2px}
    $|li:last-child:before{background:var(--rose);color:var(--red)}
    $|.snippet{display:block;margin-top:7px;padding:8px 12px;border:1px solid #e3ebe9;background:#f6f8f8;border-radius:7px;color:#163f47;font-size:14px}
    $|.origin{font-size:13px;color:var(--faded);margin-left:6px}p{margin-top:5px;line-height:1.7}
    $|aside{padding:14px 18px;border-radius:9px;background:#edf6f3;color:#125951;font-size:14px}
    $|aside p{color:#285b56;margin-top:3px}
    $|.note,.limit,.empty{margin:18px 0;color:var(--faded);font-size:14px}
    $|.note b{color:var(--teal);margin-right:14px}
    $|.limit{background:var(--sand);padding:12px 16px;color:var(--gold);border-radius:8px}
    $|footer{font-size:12px;gap:12px;flex-wrap:wrap;padding-bottom:30px;margin-top:24px}
    $|footer span:first-child{letter-spacing:.8px;font-weight:600}
    $|table{margin-top:16px;width:100%;border-collapse:collapse;text-align:left;font-size:14px}
    $|td,th{border-bottom:1px solid var(--line);padding:12px 0}th{font-size:13px;color:var(--faded)}td:last-child{color:var(--teal);font-weight:600}
    $|pre{padding:12px 0;background:#f6f8f8;border-radius:9px;font-size:14px}pre>*{display:block;text-decoration:none;padding:2px 16px}del{background:var(--rose);color:var(--red)}ins{background:var(--mint);color:var(--teal)}
    $|[hidden],body:not(.interactive) :is(.tools,.actions,.index){display:none!important}
    $|body:not(.interactive) .work{display:block}body:not(.interactive) article{margin-bottom:25px}
    $|@media(max-width:920px){.summary{padding:22px;grid-template-columns:1.5fr .65fr .65fr 1.6fr}.status{gap:10px}.status i{width:32px;height:32px;font-size:20px}h1{font-size:20px}.work,.changes{grid-template-columns:43% 57%}.detail,.changes>div{padding:24px}.tools{display:grid}.issue{padding:15px;gap:10px}}
    $|@media(max-width:740px){main,header,footer{padding-left:14px;padding-right:14px}header{min-height:0;padding-block:18px;gap:12px}.brand{font-size:19px}.brand span{font-size:12px;margin-left:0;padding-left:10px}.actions{gap:9px;flex-wrap:wrap}.summary{grid-template-columns:1fr 1fr;gap:16px;padding:20px;margin-bottom:16px}.status,.volume{grid-column:1/-1}.summary>.status+.metric,.summary>div.volume{padding:0;border:none}.summary>div.metric+.metric{padding-left:20px}.metric strong{font-size:24px}.work,.changes{display:block}.index,.changes>div:first-child{border-right:none;border-bottom:1px solid var(--line)}.rows{max-height:225px}.index .between,.tools{padding:0 16px 12px}.tools{display:flex}.index{padding:16px 0 0}.detail,.changes>div{padding:20px 16px}.issue{padding:11px 16px}h3{font-size:19px}.path small{font-size:12px}.origin{margin:0;display:block}.note b{display:block}.print{font-size:13px}nav button{padding:6px 12px}}
    $|@media print{body{background:white}.work,.changes{display:block}.actions,.tools,.index,.empty,footer{display:none!important}article[hidden]{display:block!important}article{break-inside:avoid;margin-bottom:18px}.summary,.work{border:0}.summary{padding:0}.detail{padding:0}.panel[hidden]{display:none!important}}
    $|</style></head><body><header><div class="brand">
    $|<svg viewBox="0 0 40 40" fill="none" aria-hidden="true"><rect width="40" height="40" rx="11" fill="#006c61"/><path d="M9 11h22L20 20H9m22 0H20L9 29h22" stroke="white" stroke-linejoin="round" stroke-linecap="round" stroke-width="3"/><circle cx="31" cy="20" r="2.4" fill="#8affcf"/></svg>
    $|SievePath<span>发布清单检查</span></div><div class="actions">\{switcher}
    $|<button class="print"><svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round" aria-hidden="true"><path d="M5 6V2h10v4M5 14H2V6h16v8h-3M5 11h10v7H5zM14 8.5h2"/></svg>打印报告</button></div></header>
    $|<main>\{panels.join("")}</main>
    $|<footer><span>SIEVEPATH / 离线报告</span><span>按路径判断，不检查文件内容。报告包含路径与规则原文，分享前请脱敏。</span></footer>
    $|<script>
    $|const all=(el,query)=>Array.from(el.querySelectorAll(query));
    $|function press(button,active){button.setAttribute("aria-pressed",String(active))}
    $|const panels=all(document,".panel"),tabs=all(document,"nav button");
    $|function switchPanel(n){
    $|  panels.forEach((p,i)=>p.hidden=i!==n);
    $|  tabs.forEach((b,i)=>press(b,i===n));
    $|}
    $|tabs.forEach((b,i)=>b.onclick=()=>switchPanel(i));
    $|document.querySelector(".print").onclick=()=>window.print();
    $|panels.forEach(panel=>{
    $|  const input=panel.querySelector("input");
    $|  if(!input)return;
    $|  const issues=all(panel,".issue"),articles=all(panel,"article"),filters=all(panel,".filters button");
    $|  const keys=articles.map((a,i)=>(issues[i].textContent+" "+a.querySelector("ol").textContent).toLowerCase());
    $|  let kind="all",selected=0;
    $|  function choose(i){
    $|    selected=i;
    $|    issues.forEach((b,n)=>press(b,n===i));
    $|    articles.forEach((a,n)=>a.hidden=n!==i);
    $|    panel.querySelector(".empty").hidden=i>=0;
    $|  }
    $|  function sync(){
    $|    const query=input.value.toLowerCase().trim();
    $|    filters.forEach(f=>press(f,kind===f.dataset.filter));
    $|    issues.forEach((b,i)=>b.hidden=(kind!=="all"&&kind!==b.dataset.kind)||!keys[i].includes(query));
    $|    const count=issues.filter(b=>!b.hidden).length;
    $|    panel.querySelector(".count").textContent=count+" / "+issues.length+" 项";
    $|    choose(selected>=0&&!issues[selected].hidden?selected:issues.findIndex(b=>!b.hidden));
    $|    const rows=panel.querySelector(".rows");rows.scrollTop=0;
    $|    if(selected>=0)rows.scrollTop=issues[selected].getBoundingClientRect().top-rows.getBoundingClientRect().top;
    $|  }
    $|  issues.forEach((b,i)=>b.onclick=()=>{
    $|    choose(i);
    $|    if(matchMedia("(max-width:740px)").matches)articles[i].scrollIntoView({block:"nearest"});
    $|  });
    $|  filters.forEach(f=>f.onclick=()=>{kind=f.dataset.filter;sync()});
    $|  input.oninput=sync;
    $|  sync();
    $|});
    $|switchPanel(0);
    $|document.body.classList.add("interactive");
    $|</script></body></html>
  html
}
