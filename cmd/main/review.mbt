///|
let review_limit : Int32 = 150

///|
/// Only insert external data in HTML text nodes. Show control characters
/// visibly, including bidi overrides that could disguise an extension.
fn review_text(value : String) -> String {
  let out = StringBuilder()
  let mut count = 0
  for c in value {
    if count >= 512 {
      out.write_string("… [已截短]")
      break
    }
    count += 1
    match c {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      '\'' => out.write_string("&#39;")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => {
        let n = c.to_int()
        if n < 32 ||
          (n >= 127 && n <= 159) ||
          (n >= 0x2028 && n <= 0x202e) ||
          (n >= 0x2066 && n <= 0x2069) ||
          n == 0x200e ||
          n == 0x200f {
          out.write_string("\\u{" + n.to_string(radix=16) + "}")
        } else {
          out.write_char(c)
        }
      }
    }
  }
  out.to_string()
}

///|
priv struct ReviewItem {
  path : String
  pattern : String
  label : String
  cause : String
  advice : String
  parent : String?
  source : @sieve.RuleSource?
  forbidden : Bool
}

///|
fn missing_item(item : @sieve.MissingDetail) -> ReviewItem {
  let (label, cause, advice, parent, source) = match item.reason {
    NotFound =>
      (
        "未找到",
        "当前扫描范围中没有这个路径。",
        "核对扫描根目录、构建产物和路径大小写。符号链接及 Git 元数据不会进入清单。",
        None,
        None,
      )
    IsDirectory =>
      (
        "同名目录",
        "该路径指向目录，策略要求普通文件。",
        "若要检查目录内容，请改用目录名加 /** 并启用 --strict-contents。",
        None,
        None,
      )
    NoIncludedMatch =>
      (
        "没有匹配项",
        "没有纳入的文件满足这个模式。",
        "用 filter --show-ignored 查看候选路径，核对模式与实际产物。该模式无法定位唯一原因。",
        None,
        None,
      )
    Ignored(BlockedByIgnoredParent(dir, _, src)) =>
      (
        "父目录被忽略",
        "扫描到了文件，但父目录已被排除。子文件的反选无法生效。",
        "先允许进入父目录，再忽略目录内容并反选目标文件。用 diff 确认没有意外放行其他文件。",
        Some(dir),
        Some(src),
      )
    Ignored(MatchedRule(_, src, _)) =>
      (
        "命中忽略规则",
        "规则排除了这个文件。",
        "用 explain 复核规则作用域和顺序。若确实需要发布，在同一作用域内添加更精确的反选。",
        None,
        Some(src),
      )
    Ignored(DefaultIncluded) =>
      (
        "未纳入",
        "该文件未进入清单。",
        "用 explain 核对最终判定。",
        None,
        None,
      )
  }
  {
    path: item.path.unwrap_or(item.pattern),
    pattern: item.pattern,
    label,
    cause,
    advice,
    parent,
    source,
    forbidden: false,
  }
}

///|
fn forbidden_item(hit : @sieve.ForbiddenFile) -> ReviewItem {
  {
    path: hit.path,
    pattern: hit.pattern,
    label: "禁止文件",
    cause: "文件已纳入清单，并命中禁止模式。",
    advice: "从发布目录移出此文件，或用精确的忽略规则将它排除。保留禁止策略并重新检查。",
    parent: None,
    source: None,
    forbidden: true,
  }
}

///|
fn render_item(
  item : ReviewItem,
  list : StringBuilder,
  details : StringBuilder,
) -> Unit {
  let kind = if item.forbidden { "ban" } else { "miss" }
  let category = if item.forbidden { "禁止" } else { "缺失" }
  let policy_label = if item.forbidden {
    "禁止模式"
  } else {
    "必需模式"
  }
  let path = review_text(item.path)
  let pattern = review_text(item.pattern)
  list.write_string(
    (
      $|<button class="issue \{kind}" type="button" data-kind="\{kind}"><span class="tag">\{category}</span><span class="path"><code>\{path}</code><small>\{item.label}</small></span><span class="arrow" aria-hidden="true">›</span></button>
    ),
  )
  details.write_string(
    (
      $|<article><div class="eyebrow">判定依据</div><h3><code>\{path}</code></h3><ol>
      $|<li><b>\{policy_label}</b><code class="snippet">\{pattern}</code></li>
    ),
  )
  if item.source is Some(source) {
    let file = review_text(source.file)
    let line = review_text(source.raw_line)
    details.write_string(
      (
        $|<li><b>生效规则</b> <code class="origin">\{file} · 第 \{source.line} 行</code><code class="snippet">\{line}</code></li>
      ),
    )
  }
  details.write_string("<li><b>" + item.label + "</b>")
  if item.parent is Some(parent) {
    details.write_string(
      " <code class=\"origin\">" + review_text(parent) + "</code>",
    )
  }
  details.write_string(
    (
      $|<p>\{item.cause}</p></li></ol><aside><b>建议操作</b><p>\{item.advice}</p></aside></article>
    ),
  )
}

///|
fn review_panel(
  summary : @sieve.ManifestSummary,
  missing : Array[@sieve.MissingDetail],
  forbidden : Array[@sieve.ForbiddenFile],
  strict~ : Bool,
  extra~ : String,
  context~ : String = "",
) -> String {
  let list = StringBuilder()
  let evidence = StringBuilder()
  for item in missing.iter().take(review_limit) {
    render_item(missing_item(item), list, evidence)
  }
  for hit in forbidden.iter().take(review_limit) {
    render_item(forbidden_item(hit), list, evidence)
  }
  let n = summary.missing.length()
  let bans = summary.forbidden_count
  let passed = summary.passed()
  let (tone, title, sign) = if passed {
    ("ok", "清单通过", "✓")
  } else {
    ("fail", "清单未通过", "!")
  }
  let total = summary.included_files.to_int64() +
    summary.ignored_files.to_int64()
  let ratio = if total == 0L {
    0L
  } else {
    summary.included_files.to_int64() * 10000L / total
  }
  let width = ratio.to_double() / 100.0
  let mode = if strict { "严格目录检查" } else { "默认目录检查" }
  let html = StringBuilder()
  html.write_string(
    (
      $|<section class="panel \{tone}"><div class="summary"><div class="status"><i>\{sign}</i><div><h1>\{title}</h1><small>\{mode}</small></div></div>
      $|<div class="metric"><small>未满足要求</small><strong>\{n}</strong></div><div class="metric"><small>禁止文件</small><strong>\{bans}</strong></div>
      $|<div class="volume"><div class="between"><b>文件分布</b><small>共 \{total} 个文件</small></div><div class="track"><div style="width:\{width}%"></div></div>
      $|<div class="between legend"><span>纳入 <b>\{summary.included_files}</b></span><span>忽略 <b>\{summary.ignored_files}</b></span></div></div></div>
    ),
  )
  html.write_string(context)
  if !passed {
    if n > review_limit || bans > review_limit {
      html.write_string(
        (
          $|<p class="limit">仅展示每类前 \{review_limit} 项。搜索限于已展示内容，完整结果请查看命令行输出。</p>
        ),
      )
    }
    html.write_string(
      (
        $|<div class="work"><div class="index"><div class="between"><h2>问题清单</h2><small class="count" role="status"></small></div>
        $|<div class="tools"><input type="search" aria-label="搜索路径、模式或规则" placeholder="搜索路径、模式或规则"><div class="filters"><button data-filter="all" aria-pressed="true">全部</button><button data-filter="miss" aria-pressed="false">缺失</button><button data-filter="ban" aria-pressed="false">禁止</button></div></div>
        $|<div class="rows">\{list.to_string()}</div></div><div class="detail" aria-live="polite">\{evidence.to_string()}<div class="empty" hidden>没有匹配的问题。请更换关键词或筛选条件。</div></div></div>
      ),
    )
  } else if extra == "" {
    html.write_string(
      (
        #|<div class="success"><h2>当前策略未发现违规</h2><p>本次仅检查所纳入的路径。请确认实际打包流程使用了相同的筛选规则。</p></div>
      ),
    )
  }
  html.write_string(extra)
  html.write_string("</section>")
  html.to_string()
}

///|
/// Identify the scan without embedding users' absolute directory names.
fn review_context(
  root : String,
  policy : String,
  ignore_name : String,
  rules : String,
  options : @sieve.EvalOptions,
) -> String {
  let dir = review_text(review_basename(root))
  let name = review_text(review_basename(policy))
  let source = if rules == "" {
    "分层规则 <code>" + review_text(ignore_name) + "</code>"
  } else {
    "单份规则 <code>" + review_text(review_basename(rules)) + "</code>"
  }
  let fold = if options.case_sensitive {
    "区分大小写"
  } else {
    "忽略大小写"
  }
  let prune = if options.prune_ignored_dirs {
    "父目录剪枝"
  } else {
    "扁平反选"
  }
  let note =
    $|<p class="note">扫描目录 <code>\{dir}</code> · 策略 <code>\{name}</code> · \{source} · \{prune} · \{fold}</p>
  note
}
