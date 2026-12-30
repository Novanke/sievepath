# sievepath

[![CI](https://github.com/Novanke/sievepath/actions/workflows/ci.yml/badge.svg)](https://github.com/Novanke/sievepath/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

`sievepath` 是一个零第三方依赖的 MoonBit 路径匹配与多层级联忽略规则引擎，支持 **Wasm GC** 与 **JavaScript** 双后端，并提供开箱即用的离线命令行工具。

[v0.1.39 更新说明](CHANGELOG.md#0139--2026-12-27) · [验收与复现](docs/acceptance.md) · [开发过程与 AI 使用](docs/AI_USAGE.md) · [Mooncakes](https://mooncakes.io/docs/Novanke/sievepath@0.1.39)

[贡献指南](CONTRIBUTING.md) · [开发路线图](ROADMAP.md) · [反馈问题或建议](https://github.com/Novanke/sievepath/issues/new/choose)

打包前漏了文件，或混入了禁止发布的文件？先运行下方示例，再用 [verify](#发布清单检查) 检查自己的目录。已有 MoonBit 项目可直接[安装 SDK](#安装方式)。

## 快速体验

准备 [MoonBit、Node.js 和 Git](#环境要求)。首次运行时选择一个新目录和未使用的 HTML 文件名。

```sh
git clone --branch v0.1.39 --depth 1 https://github.com/Novanke/sievepath.git
cd sievepath
moon run cmd/main --target js -- demo --html ../walkthrough.html
moon run cmd/main --target js -- verify --help
```

打开 `../walkthrough.html`，选中 `dist/app.js`，查看父目录为什么挡住反选。切换到「修复后」，核对哪些文件重新纳入、哪些被排除。演示只使用内置的 12 个文件名，不会读取或修改你的项目规则。

检查自己的发布目录时使用 [verify 离线报告](docs/release-review.md)。为每份报告选择扫描目录外的新文件名，已有文件不会被覆盖。

若只需要在终端比较两套规则，可在同一个源码目录运行 SDK 示例。

```sh
moon run examples/impact_sdk --target wasm-gc --release --deny-warn
```

在第一段结果中，`tests/output.snap` 被新增忽略，`dist/manifest.json` 被重新纳入。查看 JSON 中的 `before` 和 `after` 可追溯原因。

## 核心能力

除了基础的 Glob / `.gitignore` 布尔匹配外，`sievepath` 聚焦真实工程中的五种任务。
1. **杜绝回溯灾难（ReDoS-Free）**：段内通配（`*`, `?`, `[a-z]`, `[!0-9]`）与跨目录通配（`**`）均采用滚动布尔动态规划（Thompson NFA 前沿）实现，最坏时间复杂度严格多项式受控，免疫指数级回溯卡死。
2. **多层级联作用域与父目录剪枝**。按目录深度合并多份规则文件，默认按下文定义的 Git 忽略规则范围求值。关闭剪枝（`prune_ignored_dirs=false`）后，可以为打包清单启用扁平反选。
3. **决策归因追踪（Explain）**：回答“为什么某文件被忽略或保留”，列出完整规则命中链、被覆盖的先前规则，以及因父目录剪枝而失效的否定规则（`blocked_negations`）。
4. **静态规则审计（Audit）与变更影响分析（Diff）**：在修改或合入忽略文件前，静态发现不可达否定规则、遮蔽/重复死规则、语法错误与反斜杠路径分隔符陷阱，并对照真实目录树量化新旧规则的精确影响差异。
5. **发布清单验证（Verify）**。检查筛选后缺失的必需文件和误带的禁止文件，输出文本、JSON 或独立的离线 HTML 报告。

---

## 环境要求

- **MoonBit 编译器**：`moonc >= 1.0.0-rc3`。在送审分支根目录运行 `node scripts/check-version.mjs` 检查当前编译器。
- **Node.js**：`>= 22.16`（仅运行 JavaScript 后端产物与离线 CLI 时需要）
- **Git** 用于检出源码、检查接口变更和运行对照测试。SDK 和 CLI 运行时无需 Git。

---

## 安装方式

已有项目可在模块根目录直接运行 `moon add Novanke/sievepath@0.1.39`。从零开始试用 SDK 时，先在仓库外新建一个工程。

```sh
moon new --user demo sieve_demo
cd sieve_demo
moon add Novanke/sievepath@0.1.39
mkdir app
```

在 `app/moon.pkg` 中写入以下内容。集成到已有库包时只需添加 `import`，示例的 `pkgtype` 用于可执行入口。

```moonbit
import {
  "Novanke/sievepath" @sieve,
}

pkgtype(kind: "executable")
```

---

## 快速上手（SDK 最小示例）

将以下代码保存为 `app/main.mbt`。

```moonbit
fn main {
  // 1. 单行 Glob 快速匹配
  let hit = @sieve.glob_match("src/**/test_[0-9]?.mbt", "src/core/test_1a.mbt").unwrap()
  println("glob hit: " + hit.to_string())

  // 2. 多层级联规则编译、路径归因与静态审计
  let root = @sieve.RuleFileInput::new(".gitignore", "", "dist/\n!dist/keep.wasm\n*.log\n")
  let sub = @sieve.RuleFileInput::new("docs/.gitignore", "docs", "!*.log\n")
  let rules = @sieve.RuleSet::from_files([root, sub]).unwrap()

  // 追踪为何 dist/keep.wasm 依然被忽略，并定位被锁死的否定规则
  let detail = rules.explain_detailed("dist/keep.wasm").unwrap()
  println(detail.to_text())

  // 对规则集执行静态审计（可直接接入 CI 门禁）
  let audit = rules.audit()
  println(audit.to_text())

  // 3. 即使规则没有变，也要检查实际纳入的文件
  let policy = @sieve.ManifestPolicy::new(
    required=["/LICENSE", "dist/keep.wasm"],
    forbidden=[".env", "*.key"],
  ).unwrap()
  let report = policy.verify_explained(rules, [
    @sieve.PathEntry::new("LICENSE"),
    @sieve.PathEntry::new("dist/keep.wasm"),
    @sieve.PathEntry::new("app/.env"),
  ]).unwrap()
  println(report.to_text())
}
```

在 `sieve_demo` 根目录运行以下命令。两次输出都应包含 `glob hit: true`、`Verdict: ignored` 和 `[error][unreachable_negation]`。示例刻意忽略整个 `dist/`，因此审计会指出子文件反选被父目录阻断，示例程序正常退出。最后的 `FAIL included=2 ignored=1 missing=1 forbidden=1` 表示 `dist/keep.wasm` 没有进入清单，而 `app/.env` 被纳入。`blocked_by_ignored_parent` 会指出父目录和对应规则。

```sh
moon run app --target wasm-gc --release --deny-warn
moon run app --target js --release --deny-warn
```

---

## 内置可运行场景示例

下文的三个内置示例、CLI 和完整验证命令在 SievePath 源码仓库根目录执行。可在新目录中检出与安装包对应的版本。

```sh
git clone --branch v0.1.39 --depth 1 https://github.com/Novanke/sievepath.git
cd sievepath
```

仓库提供 3 个覆盖不同实用场景的完整可执行示例，均支持 `wasm-gc` 与 `js` 双后端运行：

```sh
# 场景 1：构建工具 / 代码扫描器的多层级联过滤与目录剪枝
moon run examples/filter_sdk --target wasm-gc --release --deny-warn
moon run examples/filter_sdk --target js --release --deny-warn

# 场景 2：CI 静态规则审计与疑难路径归因追踪
moon run examples/audit_sdk --target wasm-gc --release --deny-warn
moon run examples/audit_sdk --target js --release --deny-warn

# 场景 3：修改发布或容器忽略规则前的变更影响对比分析
moon run examples/impact_sdk --target wasm-gc --release --deny-warn
moon run examples/impact_sdk --target js --release --deny-warn
```

---

### 增量更新规则（MoonBit SDK）

编辑器或文件监听器可为每个项目创建一个 `RuleCache::new()`，在规则变动后调用 `cache.refresh(files)`。每次传入**完整的当前文件列表**，省略的文件会被移除。上面的 `filter_sdk` 示例修改子目录规则后输出 `refresh: 1 compiled, 1 reused`，根目录的 `debug.log` 仍被忽略，子目录的同名文件重新纳入。

- 缓存按文件标识、规范化作用域及同名同作用域的出现次序复用，内容按完整字符串比较。返回值包含编译、复用、移除的文件数以及有效规则数和解析问题数。移动作用域或改名按移除再添加计算。
- 更新时仍校验并排序全部作用域，按当前顺序重建规则列表和编号。作用域非法时返回错误并保留旧状态。单行语法错误与全量编译一致，更新成功后通过 `audit()` 查看。
- 可直接调用 `filter_paths`、`explain_detailed` 和 `audit`。父目录判定只在一次筛选内复用。需要比较前后版本时用 `snapshot()` 获取独立深拷贝，再调用 `compare_rulesets_paths`。
- 缓存只保留当前版本的输入文本和编译结果，不监视磁盘，也不跨 CLI 进程持久化。更改求值选项需新建缓存。单次处理可继续使用 `RuleSet::from_files`。

## 离线命令行工具（CLI）

筛选、规则求值和 JSON 格式化由 MoonBit 实现。CLI 通过 Node.js 适配目录扫描、临时文件与标准输出。

### 构建 CLI

```sh
moon build --target js --release --deny-warn
```

编译产物位于 `_build/js/release/build/cmd/main/main.js`。

五个读取规则的命令都按 64 KiB 分块读取忽略规则文件，跨块处理 UTF-8、BOM 和 CRLF。批量命令会保留编译后的模式、有效规则原文及语法错误。超长非注释行仍需拼接，内存随有效规则和诊断数增长。`verify` 的 JSON 策略仍整份读取。`diff --scope` 只编译一次未修改的规则文件。见[实测与复现](docs/architecture.md#批量规则文件读取)。

SDK 可以用 `RuleSet::from_chunks(...)` 同步送入已解码的文本块。读取失败时返回调用方的错误。用 `RuleSet::compose_shared(...)` 将单文件根规则集与 `RuleFileLocation` 配对，按目录层级重新编号。输入与输出共享模式数组，请只读使用并传入一致的 `EvalOptions`。示例见[分块编译测试](chunked_rules_test.mbt)。

`filter` 按目录顺序扫描一次，每批最多求值 512 个条目。较大的路径快照和结果分组会写到系统临时目录，筛选前请确认临时目录可写且磁盘空间充足。命令正常结束或处理已捕获的错误时会清理暂存文件，系统强制终止可能留下 `sievepath-filter-*` 目录。

`explain` 为单个目标生成解释。它按目录扫描顺序分块读取规则文件，在目标的作用域内只保留命中目标或相关祖先的规则，包括解释被阻断反选所需的规则。全局编号仍按作用域顺序和有效规则计数分配。`--rules <file>` 同样支持分块读取。MoonBit 调用方可通过 `explain_from_chunks(...)` 提供已解码的文本块，也可使用 `explain_from_reader(...)` 或 `explain_from_files(...)` 传入完整文件文本。

CLI 读取的规则文件必须是无 NUL 字节的 UTF-8 文本。五个命令读取规则时遇到无效编码、末尾截断的字符或 NUL 字节时，会向标准错误输出文件路径和原因，返回 1，不输出部分结果。`explain` 也会校验扫描到但不参与目标匹配的规则文件。合法的 U+FFFD 可正常匹配。若编辑器保存成了 UTF-16，请转换为 UTF-8 后重试。SDK 接收已解码的字符串，由调用方负责文件解码。

### 发布清单检查

`diff` 比较规则变更，`verify` 检查**当前筛选后的文件清单**。即使没有修改规则，也能发现漏发的许可证和误带的私钥文件。先按上文构建 CLI，再在干净的源码根目录执行以下命令，预期退出码为 0。

```sh
node _build/js/release/build/cmd/main/main.js verify . --policy docs/release-policy.json --json
```

需要看具体原因时，在扫描目录外保存报告。命令仍向标准输出写入完整 JSON。

```sh
node _build/js/release/build/cmd/main/main.js verify . --policy docs/release-policy.json --strict-contents --explain --json --html ../release-review.html
```

用浏览器打开 `../release-review.html`，可按路径、模式和规则筛选问题并打印。HTML 每类最多展示 150 项。报告可能包含路径和规则原文，分享前请脱敏。写出要求目标目录可写且支持硬链接。已存在的文件和扫描树内的目标会被拒绝。返回 0 表示清单通过，2 表示违规，1 表示输入或写出错误。详见[报告边界与独立验证](docs/release-review.md)。

[示例策略](docs/release-policy.json) 可按项目修改。下例适用于前端发布目录。

```json
{
  "required": ["/LICENSE", "/README.md", "dist/**/*.js"],
  "forbidden": [".env", "*.key", "secrets/**"]
}
```

- 每条 `required` 至少匹配一个纳入的普通文件。文件不存在、被忽略或只有同名目录，都不能满足要求。一个文件可以满足多条要求。
- `forbidden` 检查全部纳入的文件。一个文件命中多条禁止模式时只列第一条，满足必需模式也不能豁免。只有禁止模式时空清单通过，如需防止空发布可加 `"required": ["**"]`。
- 模式采用与 ImpactGuard 相同的正向通用 Glob。用 `/LICENSE` 或 `./LICENSE` 限定根目录，`LICENSE` 可匹配任意层的同名文件。目录内容写作 `secrets/**`。不接受 `dir/`、反选、未知字段、重复 JSON 键或空策略。策略路径相对于当前工作目录，策略文件放在扫描目录内也按普通文件处理。
- `verify [dir] --policy <file.json>` 默认扫描当前目录，与 `filter` 共享分层规则和路径语义。支持 `--flat`、`--case-insensitive`、`--ignore-name <name>` 或 `--rules <file>`，后两者互斥。跳过 `.git`、符号链接和特殊条目。只核对路径，不查文件内容，不校验压缩包；请确保打包工具使用同一份筛选规则。
- 退出码 **0** 通过，**2** 缺失或违规，**1** 表示参数、策略、规则、扫描或读写错误。未指定 `--json` 时输出文本。JSON 的 `missing` 按策略顺序列出未满足的模式，`forbidden` 按扫描顺序给出路径与命中模式。用 `explain` 排查已存在的文件为何没进入清单。
- CLI 每批最多处理 512 个条目，在系统临时目录暂存路径及违规记录，全部检查完成才开始输出。强制终止可能留下 `sievepath-verify-*`。规则与策略文件读取时仍需放入内存。
- SDK 见上方最小示例。也可调用 `ManifestPolicy::from_json_string`。大清单可用 `verify_batches(rules, batches, on_forbidden)`，输入迭代结束表示完整扫描完成。调用方应提供无重复的完整路径快照，读取失败时放弃结果。仅在返回 `Ok(summary)` 后使用回调记录，通过 `summary.passed()` 判断是否放行。

#### 检查目录内容并解释缺失

例如，发布策略文件 `policy.json` 写入 `{"required":["dist/**","/LICENSE","dist/app.js"]}`，待发布目录为 `release`。运行以下命令。

```sh
node _build/js/release/build/cmd/main/main.js verify release --policy policy.json --strict-contents --explain --json
```

- 默认通用 Glob 允许末尾 `**` 匹配零段，普通文件 `dist` 也能满足 `dist/**`。加上 `--strict-contents` 后，末尾为 `/**` 的必需模式要求目录下至少有一个纳入的普通文件。同名文件、空目录或只有被忽略文件的目录都不通过。`dist/**/*.js` 仍匹配 `dist/app.js`。禁止模式保留原语义。
- `--explain` 独立可用，不改变判定。文本增加 `[reason]` 行，JSON 增加与 `missing` 同序的 `missing_details`。根目录限定的 `/LICENSE`、`./LICENSE` 和多段字面路径 `dist/app.js` 能区分扫描快照未找到（`not_found`）、同名目录（`is_directory`）、被规则忽略（`ignored`）及父目录剪枝（`blocked_by_ignored_parent`）。后两者的 `evidence.source` 包含规则文件、行号和原文。忽略大小写时若有多个同名候选，优先展示第一个被忽略的文件。
- 通配符及未限定目录的文件名（如 `LICENSE`）只报告 `no_included_match`。不会为未扫描到的文件推断一条规则。清单范围仍排除 Git 元数据、符号链接和特殊文件。
- SDK 用 `policy.with_strict_contents()` 取得新策略，原策略不变。`policy.verify_explained(rules, entries)` 返回原报告和缺失详情。分批调用 `policy.check_batches(rules, batches, on_forbidden, explain=true)` 时，传入包含目录和被忽略文件的完整快照。仅为精确路径记录证据，无需二次扫描。

### 常用子命令

```sh
# 1. 按目录内各级 .gitignore 筛选保留文件（支持 --show-ignored / --flat / --json）
node _build/js/release/build/cmd/main/main.js filter .

# 2. 解释特定路径为何被忽略或保留（输出完整命中链与被阻断的反选规则）
node _build/js/release/build/cmd/main/main.js explain . _build/js/release/build/cmd/main/main.js

# 3. 对单个规则文件或整个目录的忽略文件做静态审计（发现 error 返回退出码 2，--strict 时含 warning 也返回 2）
node _build/js/release/build/cmd/main/main.js audit .gitignore --strict

# 4. 修改忽略规则前，预览对真实目录树的影响差异（新增忽略 / 重新纳入）
node _build/js/release/build/cmd/main/main.js diff --before examples/cli/before.ignore --after examples/cli/after.ignore --dir examples --json

# 5. 只预览 filter_sdk/.gitignore 的修改，同时应用其他目录中的规则
node _build/js/release/build/cmd/main/main.js diff --dir examples --scope filter_sdk --before examples/cli/before.ignore --after examples/cli/after.ignore --json
```

示例快照将忽略规则从 `main.mbt` 改为 `moon.pkg`。第 4 条命令会在三个 SDK 目录中分别新增忽略 `moon.pkg`，重新纳入 `main.mbt`。第 5 条仅影响 `filter_sdk` 下这两个文件。

```sh
node _build/js/release/build/cmd/main/main.js audit --independent examples/cli/before.ignore examples/cli/after.ignore --strict --json
```

审计提示 `duplicate_rule` 时，注意检查两次出现之间的规则。例如依次写入 `*.log`、`!keep.log`、`*.log`，最后一条会重新忽略 `keep.log`。若要保持筛选结果，应保留最后一条，考虑删除第一条，并用 `diff` 复核。删除规则可能改变解释链和编号。

默认 `audit A B` 将两份输入合并求值。检查独立仓库时使用 `audit --independent A B`，每个目录或规则文件都是独立项目，目录内部仍按层级加载规则。上例汇总 2 个项目、2 条规则、0 条诊断。JSON 的 `projects` 按输入顺序保留每个 `target` 和单独审计得到的 `report`，顶层汇总规则和诊断数量。SDK 可用 `AuditBatch::new([(名称, 规则集.audit()), ...])` 汇总独立报告。

诊断不会中断后续项目。任一项目有错误（或 `--strict` 下有警告）时整体返回 2。读取失败返回 1，不输出部分报告。处理时逐个编译项目，所有项目的诊断会保留到开始分块输出。

扫描选项 `--ignore-name` 只接受文件名，例如 `.gitignore`。传入 `./.gitignore` 等路径时返回 1，避免静默漏读。

### CI 脚本注意事项

- 只查看帮助时使用 `sievepath --help`、`sievepath -h` 或 `sievepath verify --help`。把全局帮助放在命令前面（例如 `sievepath --help verify dist --policy policy.json`）会返回 1，不生成报告。执行检查时请去掉帮助参数。
- `filter`、`explain`、`audit` 会拒绝空字符串位置参数。检查脚本传入的目录和路径变量，避免误用后一个参数。
- `--ignore-name` 按文件名原文查找。Windows 会拒绝 `*.ignore`、`C:.gitignore` 等含非法字符的名称。Linux 上 `*.ignore` 只匹配字面同名文件。合法的文件名仍可能不存在，请关注审计报告中的规则数。
- `filter` 和 `explain` 同时收到 `--rules` 和 `--ignore-name` 时仍只读取 `--rules` 指定的文件，并向标准错误输出提示。要逐目录加载规则，请只传 `--ignore-name`。`verify` 继续拒绝两者混用。

Windows 扫描会跳过任意大小写拼写的 `.git` 目录和同名文件，包括工作树指针文件。`--ignore-name` 也拒绝这些保留名称。对于 `.gitignore`，优先使用指定的精确拼写。只有文件系统能按请求名称找到该普通文件时，才接受 `.GITIGNORE`、`.GitIgnore` 等变体。规则来源保留实际文件名，`diff --scope` 的替换快照仍显示逻辑路径。

Linux 继续精确识别 `.git` 与 `.gitignore`，所以 `.GIT` 可以是普通项目目录。以上行为独立于 `--case-insensitive`，该选项控制规则与路径的匹配。其他自定义规则文件名保持精确匹配，`--rules` 仍直接使用指定的规则文件。

在 CI 中，`diff` 的 `--before`、`--after`、`--dir`、`--scope` 以及各命令支持的 `--rules`、`--ignore-name`、`--policy` 每项最多传一次。即使值相同，重复指定也会在读取文件前返回 1，错误写入标准错误，标准输出为空。例如，第二个 `--after` 会触发 `duplicate argument: --after`。CI 应只在退出码为 0 时放行。

`diff` 可以多次传入 `--deny-include` 和 `--deny-ignore`，`audit` 可以接收多个目标。`verify` 仍拒绝重复开关，其他命令允许重复布尔开关。

带值选项必须给出非空值。以 `--` 开头的路径可加 `./` 前缀。参数不完整时 CLI 返回 1。审计发现错误或严格模式下发现警告时返回 2。

`--scope` 指定相对 `--dir` 的实际目录，根目录用 `--scope .`。目录名使用扫描时的准确拼写。两份快照分别覆盖该目录的 `.gitignore`，其他已发现的 `.gitignore` 参与两次求值。新增或删除规则文件时可以用空文件表示其中一种状态。两次求值使用同一组现有路径，快照规则的来源显示为被替换的 `.gitignore` 路径。

`diff` 扫描一次目录树，按每批最多 512 个条目比较，汇总完计数后按原有分组写出结果。与 `filter` 一样，它使用系统临时目录暂存较大的路径与输出分组。 [大目录 diff 实测](docs/architecture.md#14-大目录-diff-实测)

---

### 在 CI 中拦截规则变更

给 `diff` 增加可重复的 `--deny-include <glob>`（禁止重新纳入）或 `--deny-ignore <glob>`（禁止新增忽略）。例如在比较发布清单时加上 `--deny-include ".env" --deny-ignore "/LICENSE" --deny-ignore "src/**/*.mbt"`。没有内置黑名单。用引号保护模式，避免 shell 先展开。

在仓库根目录运行以下示例，预期退出码为 **2**。三个 SDK 目录下的 `moon.pkg` 变为忽略，`filter_sdk/main.mbt` 被重新纳入，合计 4 条风险。

```sh
node _build/js/release/build/cmd/main/main.js diff --dir examples --before examples/cli/before.ignore --after examples/cli/after.ignore --deny-ignore "moon.pkg" --deny-include "filter_sdk/*.mbt" --json
```

- 保护模式使用 SievePath 通用 Glob，始终相对 `--dir`，即使指定了 `--scope`。无斜杠的名称匹配任意层的同名条目，前导 `/` 或 `./` 锚定根目录，拒绝路径中的 `..` 和中间的 `.` 段。支持 `--case-insensitive`。不接受反选，匹配多个模式时只报告同方向首个命中。文件和目录分别计数，保护目录内容请使用 `dir/**`。
- 退出码 0 表示没有受保护的变化，2 表示命中风险，1 表示参数、读取或输出错误等。保护模式遇到规则解析错误也返回 1。JSON 的 `risk_count` 和 `risks` 给出数量、方向、路径、目录标记与模式，`impact` 保留原始对比及解释链。未指定保护选项时输出不变。
- 只检查当前扫描范围内发生忽略状态变化的条目，不读取文件正文，不识别已纳入且状态未变的敏感文件，也不检查文件是否缺失。风险明细按批次暂存。
- SDK 见 `examples/impact_sdk/main.mbt`。先检查两份规则集的 `parse_issues`，再通过 `ImpactGuard::new(...)` 编译保护模式并复用 `check(impact)`。含非法路径的报告会返回错误。每条 `ImpactRisk` 保留原始 `PathImpact`，可追踪变更前后的规则来源。

## Git 兼容范围与验证

默认模式以 [Git 2.54.0 的 gitignore 手册](https://git-scm.com/docs/gitignore/2.54.0) 为语义基准，面向工作目录树内的普通文件与目录。在规范化相对路径上，目标是使目录级 `.gitignore` 的作用域、顺序覆盖、否定规则、目录专用规则、父目录剪枝及独立 `**` 路径段的判定与 Git 一致。

在默认 Git 模式中，独立路径段内连续两个或更多未转义星号均可跨目录。例如 `a/***/y` 匹配 `a/y`、`a/i/y` 和 `a/i/j/y`。若其后的分隔符写成 `\/`，则至少需要一层目录。`i***` 仍只匹配单个路径段。通用 `glob_match` 和 `--flat` 仍只将独立的 `**` 视为跨目录通配符。

`audit` 比较重复和遮蔽规则时会区分字符类中的字面连字符与范围。例如 `[a\-z].b` 匹配 `-.b`，`[a-z].b` 匹配 `b.b`，两条规则应同时保留。忽略大小写时，`[A-z]` 仍包含下划线等标点。审计只识别可确定的结构关系，不穷举所有等价写法。

`audit` 也检查反选路径中第一个必须经过的通配符目录。例如 `logs/*/` 后写 `!logs/*/keep.log`，所有直接子目录都被剪枝，审计会报告 `unreachable_negation` 并返回 2。再加一行 `!logs/api/` 后，`logs/api/keep.log` 可重新纳入，其他目录仍可能被阻断。可用 `explain` 核对具体路径。`--flat` 不检查父目录剪枝。

这项检查只在固定前缀下能证明所有直接子目录均被忽略时报告错误。可能放行目录的规则会使检查保守跳过，不对任意通配符之间的包含关系作推断。`**` 可以跨零层目录，不能单凭它认定父目录不可达。

默认 Git 模式下，字符类中的斜杠也会把规则限定到当前作用域，例如 `[!/]*.txt` 只匹配本层的文本文件。只有制表符的行是有效规则，会占用一个全局编号，后续规则编号可能与 0.1.28 不同。通用 Glob 和扁平模式保留原有处理。

固定用例的验证终点是同一路径的「保留或忽略」结果。[固定用例](scripts/verify_gitignore.mjs)使用 `git check-ignore --no-index` 对照 CLI `filter` 和 `explain`，包括忽略大小写的回归用例。包含两种大小写模式下的 Git 元数据目录、混合大小写规则文件和子目录反选。标准 Windows 环境有 25 个场景、128 条路径，Ubuntu 另含字面制表符和反斜杠等场景，合计 28 个场景、144 条路径。CI 日志记录运行器的 Git 版本。

在 Git 模式开启 `--case-insensitive` 时，单独列出的字符与范围有区别。例如 `[A].txt` 不忽略 `a.txt` 或 `A.txt`，`[!A].txt` 会忽略两者。要匹配这两个名字，可以用 `a.txt` 或 `[a].txt`。普通字母、范围 `[A-Z]` 和 POSIX 类保持各自的匹配语义。反斜杠转义的大写字母也按字面与折叠后的输入比较。大小写折叠只针对 ASCII。通用 Glob、扁平模式和清单策略模式不采用这一 Git 特例。

[固定种子生成器](dev/git_parity)用 MoonBit 生成多级目录、规则和文件，在临时 Git 仓库中分别设置 `core.ignoreCase=false` 和 `true`。每个种子创建 48 个独立作用域、144 份规则文件和 1,344 个候选文件。程序批量查询 Git，逐路径核对 CLI 筛选和 SDK 裁定，再比对完整求值与单路径解释。自 0.1.38 起还独立核对 Git 报告的生效规则文件和行号，包含反选、父目录阻断及无匹配情形。详见[交叉验证方法](docs/release-review.md#怎样独立验证)。失败时打印种子、模式、路径和对应的规则文本，退出时清理临时目录。构建 JS 后，可在仓库根目录单独重放：

```sh
node _build/js/release/build/dev/git_parity/git_parity.js 20261218
```

可用种子为 1 至 2147483646 的整数。CI 还运行 42 和 314159。生成器覆盖受支持的规则组合，不包含所有可能的 Git 模式。比如倒序范围 `[z-a]` 仍按 SievePath 的既有约定报告语法错误，不模拟 Git 对此类输入的容错行为。

默认忽略模式对有效 UTF-8 路径按字节匹配 `?` 和括号表达式。比如 `?.log` 匹配 `a.log`，而 `é.log` 与 `测.log` 分别需要两个和三个问号。通用 `glob_match(...)` 与 `--flat` 仍按 Unicode 标量匹配。

POSIX CLI 使用 `/` 作为路径分隔符，因此 `box\item.txt` 和 `box/item.txt` 是两条不同的路径。规则文本用 `\\` 匹配一个字面反斜杠。Windows CLI、通用 Glob 和 SDK 的默认路径选项仍支持 `/` 与 `\` 两种分隔符。SDK 处理 POSIX 真实路径时可显式使用 `EvalOptions::default().with_posix_paths()`，文件路径和规则文件的作用域都会按该选项解析。

Git 索引和跟踪状态、`.git/info/exclude`、`core.excludesFile`、非 UTF-8 文件名和符号链接行为均在对照范围之外。解释格式、静态审计与变更对比由 SievePath 自行定义。Docker 的完整规则行为也在本次对照范围之外。

UTF-8 规则文件支持 LF 和 CRLF 换行。每份规则文件开头的一个 BOM 会在解析前去掉，后续的 U+FEFF 仍按字面字符处理。规则来源的行号与文件一致。

以下根目录 `.gitignore` 规则只放行 `dist` 下的指定文件。

```gitignore
dist/**
!dist/keep.wasm
```

- `dist/**` 匹配 `dist` 内的条目，遍历器仍会进入 `dist`。`dist/keep.wasm` 被保留，`dist/drop.wasm` 被忽略。
- 如果改用 `dist/`，目录本身被忽略，`!dist/keep.wasm` 会被父目录剪枝阻断。
- 如果目标是 `dist/sub/keep.wasm`，`dist/**` 也会忽略其父目录 `dist/sub`。应先加 `!dist/sub/`，再加 `!dist/sub/keep.wasm`。

默认模式下，`release-[[:digit:]].zip` 会忽略 `release-7.zip`，保留 `release-d].zip`。规则中的 `dist//keep.wasm` 也会保留正常路径 `dist/keep.wasm`，因为重复分隔符保留在规则中。

构建 JS 版本后运行 `node scripts/verify_gitignore.mjs`，即可用真实目录和 Git 重现上述差异。

## 完整验证与复现

以下命令在送审分支 `main` 的仓库根目录运行。快速体验使用的 `v0.1.39` 标签和 Mooncakes 包保留发布时的内容。要逐字复核 `moon info` 输出，建议使用生成接口文件时的 `moonc v1.0.0-rc3+59b6157b9`。

```sh
moon version --all
node --test scripts/check-version.test.mjs
node scripts/check-version.mjs
moon fmt --check
moon info
git diff --exit-code -- '*.mbti'
moon check --target wasm-gc --deny-warn
moon check --target js --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
moon build --target wasm-gc --release --deny-warn
moon build --target js --release --deny-warn
moon run examples/filter_sdk --target wasm-gc --release --deny-warn
moon run examples/filter_sdk --target js --release --deny-warn
moon run examples/audit_sdk --target wasm-gc --release --deny-warn
moon run examples/audit_sdk --target js --release --deny-warn
moon run examples/impact_sdk --target wasm-gc --release --deny-warn
moon run examples/impact_sdk --target js --release --deny-warn
node scripts/verify_cli.mjs
node scripts/coverage.mjs
node scripts/verify_readme.mjs
node scripts/verify_gitignore.mjs
node _build/js/release/build/dev/git_parity/git_parity.js 20261218
node _build/js/release/build/dev/git_parity/git_parity.js 42
node _build/js/release/build/dev/git_parity/git_parity.js 314159
```

在 Git 检出目录运行 `node scripts/coverage.mjs`，脚本会在临时目录单独运行 JS 单测，汇总核心库、CLI 和全仓的行覆盖率并清理临时目录。核心库低于 94% 时退出码为 1。CI 将汇总和逐文件明细写入 GitHub Actions 的任务摘要。独立 CLI 进程的验证结果单列，统计方法见[验收说明](docs/acceptance.md#覆盖率如何解读)。

批量筛选在同一批次内复用父目录的剪枝判定。可用两个版本的 JS 构建产物运行 `node scripts/benchmark_filter.mjs <before.js> <after.js>`。命令先用 MoonBit 工具链构建基准驱动，然后在两组真实临时目录中验证输出一致性并测量耗时和峰值内存。

在上述基准命令末尾加 `--explain`，可测量单路径解释，并对照带全局规则编号的完整 JSON。 [单路径解释实测](docs/architecture.md#9-单路径解释实测)

用 `--explain-many-rules` 测量规则文件密集的目录，核对完整 JSON 和具体的全局规则编号。 [多规则文件解释实测](docs/architecture.md#10-多规则文件解释实测)

用 `--explain-large-rule-text` 测量大量规则文本的逐文件读取。 [规则文本读取实测](docs/architecture.md#11-规则文本读取实测)

用 `--explain-stream-rules` 测量一份超大规则文件的分块读取。 [超大规则文件实测](docs/architecture.md#12-超大规则文件分块读取实测)

用 `--diff` 测量单文件和作用域模式下的大目录规则对比。

用 `--explain-large-root` 测量超大根 `.gitignore` 下的单路径解释。 [超大根规则文件实测](docs/architecture.md#15-超大根规则文件的单路径解释实测)

用 `--audit` 对照大规则集的完整审计 JSON、`--strict` 退出码、耗时和峰值内存。 [大规则集审计实测](docs/architecture.md#16-大规则集审计实测)

用 `--audit-negations` 对照大量反选共享目录和分布在多个目录时的审计开销。每次调用 `audit()` 都会根据当前规则重新判定，保留首个阻断目录和最终生效规则的来源。 [反选审计实测](docs/architecture.md#17-反选审计实测)

若反选指向大量不同的目录，`audit` 会按需为所在作用域建立路径前缀和目录名索引。用 `--audit-directories` 对照 2,048 个项目目录中的阻断规则来源、完整 JSON、耗时和峰值内存。 [独立目录审计实测](docs/architecture.md#19-独立目录审计实测)

`audit` 和 `audit --json` 自动分块写出，标准输出缓冲区满时等待下游读取。MoonBit 调用方可以逐块消费 `report.text_chunks()` 或 `report.json_chunks()`，按顺序直接写出即可。需要完整字符串时可调用 `report.to_text()` 或 `report.to_json_string()`。用基准选项 `--audit-output` 复现大报告对照。 [审计报告分块输出实测](docs/architecture.md#18-审计报告分块输出实测)

`filter --json` 保持原有字段、分组顺序和组内顺序，并在标准输出缓冲区满时等待。MoonBit 调用方可通过 `FilterReport::json_chunks()` 按需读取片段，通过 `to_json_string()` 获取完整字符串。 [多目录与大目录实测](docs/architecture.md#8-多目录筛选实测)

---

## 项目结构

```text
sievepath/
├── types.mbt              # 公共配置与核心输入基础类型
├── path.mbt               # 跨平台 POSIX 路径规范化、祖先链与作用域相对化
├── pattern.mbt            # Glob / Ignore 词法语法编译器与精确语法错误诊断
├── matcher.mbt            # 无回溯灾难（ReDoS-Free）滚动 DP 段/路径匹配器
├── rule_cache.mbt         # 规则文件增量编译和独立快照
├── engine.mbt             # 多层级联作用域求值引擎与父目录剪枝 / 扁平双模式
├── explain.mbt            # 决策归因追踪、被阻断否定规则识别与批量过滤
├── audit.mbt              # 静态规则审计器（不可达反选、遮蔽、重复、通配、语法）
├── audit_index.mbt        # 按目录作用域和模式索引审计候选
├── audit_candidates.mbt   # 按路径前缀和目录名筛选祖先目录的候选规则
├── manifest.mbt           # 发布清单必需文件和禁止文件检查
├── impact_guard.mbt       # 变更保护规则与风险报告
├── diff.mbt               # 规则变更影响对比分析器
├── format.mbt             # 确定性 RFC 8259 JSON 与终端可读文本格式化器
├── *_test.mbt             # 覆盖核心功能与边界压力的完整黑盒测试套件
├── examples/              # filter_sdk / audit_sdk / impact_sdk 三个双后端可运行示例
├── cmd/main/              # MoonBit CLI、离线报告与 Node.js 适配
├── dev/git_cases/         # 双后端 SDK 和真实 Git 共用的固定用例
├── dev/git_parity/        # 固定种子生成目录与规则，批量对照真实 Git
├── dev/benchmark_filter/  # 真实目录性能与输出对照的 MoonBit 驱动
├── scripts/               # CLI 端到端验证和 Git 差异测试
├── docs/architecture.md   # 核心算法复杂度与语义边界说明
└── .github/workflows/ci.yml
```

集成前可先查看[公开接口与内部实现](docs/architecture.md#公开接口与内部实现)。更多算法设计与语义细节请参见 [docs/architecture.md](docs/architecture.md)。

---

## 相关工具与实现来源

- 只想判断一个模式能否匹配一条路径，可参考 [justjavac/glob](https://mooncakes.io/docs/justjavac/glob)。需要向匹配器添加忽略规则并查询路径，可参考 [mizchi/bit_ignore](https://mooncakes.io/docs/mizchi/bit_ignore)。
- [moonbitstack/moonglob](https://github.com/moonbitstack/moonglob) 提供 POSIX 与 Windows 路径运算、沙箱路径解析、Glob 和忽略规则匹配，也可返回命中行。需要合并多级规则文件、追踪反选为何失效或分块读取大型规则集时，可使用 SievePath 的规则集和解释接口。
- [moonbit-community/rg](https://github.com/moonbit-community/rg.mbt) 将 ripgrep 移植到 MoonBit，面向目录遍历与文本搜索。可以先用 SievePath 审计筛选规则、检查发布清单，再把纳入的文件路径交给搜索工具。路径由调用方传递。
- SievePath 侧重把筛选决定解释给维护者。比如打包时少了清单文件，可用 Explain 找到阻断反选的父目录，用 Audit 找出同类规则，再用 Diff 检查改动波及哪些文件。ImpactGuard 可把关键路径约束放进 CI，RuleCache 可在编辑规则时复用未修改文件的编译结果。
- SievePath 使用 MoonBit 独立实现匹配与审计，未移植上述项目，也未将它们作为依赖。以 [Git 2.54.0 手册](https://git-scm.com/docs/gitignore/2.54.0) 为语义基准，用 Git 命令做差异测试。匹配时无需启动 Git，兼容边界见[验证说明](#git-兼容范围与验证)。

## 开源许可证

Copyright 2026 Novanke.

本项目以 Git 忽略规则语义为参考，使用 MoonBit 实现匹配与审计逻辑，采用 OSI 认可的 **Apache License 2.0** 开源许可证发布，完整条款见 [LICENSE](LICENSE)。
