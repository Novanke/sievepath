# SievePath 验收与复现

## v0.1.39 验收速查

[发布说明](https://github.com/Novanke/sievepath/releases/tag/v0.1.39) · [标签源码](https://github.com/Novanke/sievepath/tree/v0.1.39) · [更新说明](../CHANGELOG.md) · [完整验证命令](../README.md#完整验证与复现) · [开发与 AI 使用说明](AI_USAGE.md)

### 送审环境复核

从送审快照的仓库根目录运行以下命令。编译器检查随 `main` 更新，已发布的 `v0.1.39` 标签和 Mooncakes 包保持原样。下文历史记录中的工具链版本仅用于回溯。

```sh
moon version --all
node --test scripts/check-version.test.mjs
node scripts/check-version.mjs
```

版本测试覆盖 rc1、rc2 拒绝，rc3、rc10 和正式版通过，以及版本冲突和命令失败。最后一条命令实际执行 `moonc -v`，版本过低或无法识别时返回非零退出码。

### 从一个漏发案例开始

在 v0.1.39 源码根目录运行 `moon run cmd/main --target js -- demo --html ../walkthrough.html`，文件名须未被占用。用浏览器打开报告，核对 `dist/app.js` 被父目录剪枝阻断的证据。切换到「修复后」，确认该文件被重新纳入，`.env`、`config/prod.key` 被排除。示例始终使用同一组 12 个文件名。要检查自己的目录，请运行 [verify](release-review.md#用实际目录检查)。

### 九项要求与复核方法

| 验收项 | 0.1.39 复核入口 | 核查重点 |
| --- | --- | --- |
| 1. MoonBit 与编译器 | [模块清单](../moon.mod) · `moon version --all` | 75 个 MoonBit 源文件，含测试、示例和开发工具。无第三方包依赖。送审最低版本为 `moonc 1.0.0-rc3`。本地使用 `v1.0.0-rc3+59b6157b9` 复验，Windows 和 Ubuntu CI 在构建前执行版本检查。 |
| 2. 公开仓库与记录 | [提交历史](https://github.com/Novanke/sievepath/commits/v0.1.39/) · [版本差异](https://github.com/Novanke/sievepath/compare/v0.1.38...v0.1.39) | 核对标签、修复记录与对应 CI 的提交号 |
| 3. 源码结构与功能 | [公开接口](../pkg.generated.mbti) · [架构](architecture.md) · [报告实现](../cmd/main/review.mbt) | 对照 v0.1.38，根包与公开接口保持不变。命令行参数校验见 [入口](../cmd/main/main.mbt) 和 [扫描文件名](../cmd/main/scan_names.mbt) |
| 4. 可复现文档 | [安装与使用](../README.md#安装方式) · `node scripts/verify_readme.mjs` | 双后端运行 README 示例，检查命令、输出、许可和版本 |
| 5. 持续集成 | [工作流](../.github/workflows/ci.yml) · [公开运行记录](https://github.com/Novanke/sievepath/actions/workflows/ci.yml) | Ubuntu 与 Windows 运行格式、接口、双后端检查、测试、发布构建与真实 Git 对照 |
| 6. 可运行示例 | [三个 SDK 示例](../examples) · [离线演示](release-review.md) | 两个后端共六次 SDK 运行。演示显示违规到通过，Git 独立重放三处变化 |
| 7. 核心路径测试 | [独立验证方法](release-review.md#怎样独立验证) · [覆盖率口径](#覆盖率如何解读) | Windows 本地 Wasm GC 113/113，JS 140/140，CLI 51 个场景。根包覆盖率 95.98%，CI 下限 94% |
| 8. Mooncakes | [版本文档](https://mooncakes.io/docs/Novanke/sievepath@0.1.39) · [注册表元数据](https://mooncakes.io/api/v0/manifest/Novanke/sievepath@0.1.39) | 检查模块名、精确版本和构建状态，按下节在仓库外调用 |
| 9. 许可与来源 | [Apache-2.0 正文](../LICENSE) · [实现来源](../README.md#相关工具与实现来源) | 许可全文摘要、清单及 README 一致性由脚本检查。Git 仅作为语义基准和测试工具 |

### 复现 0.1.39 的命令行修复

在仓库根目录执行 `moon build --target js --release --deny-warn` 和 `node scripts/verify_cli.mjs`。最后四组场景会创建临时目录，检查进程退出码、标准输出、错误提示和报告文件。脚本退出时清理夹具。

| 检查 | 预期结果 |
| --- | --- |
| 全局 `--help` 或 `-h` 后追加 `verify` 和策略 | 退出 1，标准输出为空，不生成 HTML。单独帮助与 `verify --help` 仍退出 0 |
| 目录或目标被脚本展开为空字符串 | `filter`、`explain`、`audit` 退出 1，后续路径不会替代空参数 |
| `--ignore-name "*.ignore"` | Windows 拒绝非法文件名。Linux 按字面文件名读取，不展开星号 |
| 两种顺序混用 `--rules` 和 `--ignore-name` | `filter`、`explain` 的标准输出与单独 `--rules` 一致，标准错误给出提示。`verify` 退出 1 |

可手动运行 `node _build/js/release/build/cmd/main/main.js --help verify . --policy docs/release-policy.json` 检查第一项。移除开头的 `--help` 后才会执行策略检查。策略违规返回 2，参数错误返回 1。

### 全新工程验证

在仓库外的空目录执行 [README 安装与完整示例](../README.md#安装方式)。固定使用 `moon add Novanke/sievepath@0.1.39`。确认 `moon.mod` 依赖版本与安装目录内模块版本一致，且无本地路径替代。分别运行以下命令。

```sh
moon run app --target wasm-gc --release --deny-warn
moon run app --target js --release --deny-warn
```

两个后端都应正常退出，输出包含 `glob hit: true`、`Verdict: ignored`、`[error][unreachable_negation]` 和 `FAIL included=2 ignored=1 missing=1 forbidden=1`。示例特意设置了违规路径。实际流水线用 `verify` 的退出码决定是否放行。

### 工具链兼容性

v0.1.38 开发期间，首次 CI 在 `moon info` 的文件差异检查失败。用临时安装的 `moon 0.1.20261218`、`moonc v1.0.0-rc3+59b6157b9` 复现新版生成文件的首行变更。随后 `--deny-warn` 检出了 `pub_struct_all_private`。`ImpactGuard`、`ManifestPolicy`、`RuleCache` 在接口文件中现在显示为 `type`，字段依旧不可从包外访问，保留原有构造函数和方法。CI 仍逐字核对所有接口文件，并拒绝编译警告。

### 交叉验证边界

- [固定用例](../dev/git_cases)在两种后端各检查 26 个场景、134 条路径。真实目录测试还依赖平台行为，Windows 上共 25 个场景、128 条路径。两组有重叠，不能相加。
- [种子重放](../dev/git_parity)分别核对 Git 判定与生效规则文件、行号。三个种子、两种大小写模式共 8,064 组，差异为 0。[清单真值表](../manifest_oracle_test.mbt)另覆盖 864 组组合，预期值来自目录状态。
- HTML 是便于人读的摘要，每类最多 150 项。完整结果保留在 CLI 和 JSON。报告不写入被检查的目录，也不会覆盖目标文件。它只根据路径检查，不分析文件内容。

## v0.1.37 历史基线

[发布说明](https://github.com/Novanke/sievepath/releases/tag/v0.1.37) · [标签源码 764867e](https://github.com/Novanke/sievepath/tree/v0.1.37) · [Mooncakes 0.1.37](https://mooncakes.io/docs/Novanke/sievepath@0.1.37) · [完整验证命令](../README.md#完整验证与复现)

想直接试用 SDK，可按[当时的安装记录](#0137-全新工程验证)操作。想核对一次真实的规则修复，可从[固定种子对照](#0132-固定种子-git-对照--2026-12-18)开始。

| 验收项 | v0.1.37 的证据 | 复核入口 |
| --- | --- | --- |
| MoonBit 为主 | 66 个 `.mbt` 文件共 12,137 行，含测试、示例和开发工具。其中根包非测试代码 22 个文件、5,046 行。无第三方包依赖 | [清单](../moon.mod) · [公开接口与内部实现](architecture.md#公开接口与内部实现) |
| 公开与可追踪 | 标签含 52 次提交。补充本文前，GitHub 显示 41 次工作流运行、8 个仓库主题。标签提交的 Windows 和 Ubuntu 检查均通过 | [提交历史](https://github.com/Novanke/sievepath/commits/v0.1.37/) · [对应 CI](https://github.com/Novanke/sievepath/actions/runs/50823843908) |
| 能够运行 | Wasm GC 111/111、JS 133/133，三个 SDK 示例各运行两个后端。CLI 45 个场景，Windows 固定 Git 对照 25 个场景、128 条路径，另有 8,064 次固定种子判定无差异。根包 JS 单测行覆盖率 95.84%，CI 下限 94% | [工作流](../.github/workflows/ci.yml) · [覆盖率口径](#覆盖率如何解读) |
| 本期工作与交付 | 0.1.31 至 0.1.37 新增发布清单检查、缺失解释与严格目录检查，修复误筛和参数覆盖。注册表 `build_status=success`，全新工程已验证安装与调用 | [变更记录](../CHANGELOG.md) · [注册表元数据](https://mooncakes.io/api/v0/manifest/Novanke/sievepath@0.1.37) |
| 开源合规 | 使用 Apache-2.0。CI 检查许可正文摘要、清单和 README 声明，Git 手册作为语义参考 | [许可证](../LICENSE) · [验证脚本](../scripts/verify_readme.mjs) · [参考范围](../README.md#相关工具与实现来源) |
| AI 使用与开发取舍 | 记录任务分工、父目录剪枝与末尾 `/**` 的修复过程、回归用例与验证边界 | [开发记录](AI_USAGE.md) · [真实 Git 测试](../scripts/verify_gitignore.mjs) |

统计快照取自 2026-12-22 补充文档之前。当时 Mooncakes 显示模块累计下载 242 次，该数字不代表独立用户数。文件数和行数按标签内的物理行统计，包含注释和空行，末尾换行不额外计一行。根包统计只含仓库根目录的非测试 `.mbt` 文件。完整克隆后用 `git rev-list --count v0.1.37` 核对提交数。

## 0.1.37 全新工程验证

2026-12-22 在 Windows 上的仓库外创建临时工程。首次安装命中本地缓存。为了核实注册表中的包，另建工程并单独为 `moon add` 指定空的临时 `MOON_HOME`，确认重新克隆索引并下载指定版本。包内 97 个文件逐一与标签中的 Git 文件对象匹配。未打包的 6 个文件是 Git 配置、忽略列表、CI 工作流及三份问题模板。

```text
moon version --all
moon 0.1.20261126 (ccd306a 2026-11-26)
moonc v1.0.0-rc1+3c0520448 (2026-11-26)
moonrun 0.1.20261126 (ccd306a 2026-11-26)
node --version
v24.21.0
```

在空目录中运行以下命令。Windows 如提示无法创建示例工程的 README 符号链接，确认工程已创建后可继续，本次安装和运行均正常。

```sh
moon new --user demo sieve_demo
cd sieve_demo
moon add Novanke/sievepath@0.1.37
mkdir app
```

将 [README 的导入配置](https://github.com/Novanke/sievepath/blob/v0.1.37/README.md#安装方式)和[完整示例](https://github.com/Novanke/sievepath/blob/v0.1.37/README.md#快速上手sdk-最小示例)分别保存为 `app/moon.pkg` 和 `app/main.mbt`，再运行以下命令。

```sh
moon run app --target wasm-gc --release --deny-warn
moon run app --target js --release --deny-warn
```

两个进程均返回 0，标准输出逐字一致。关键输出如下。

```text
glob hit: true
Verdict: ignored
[error][unreachable_negation] .gitignore:2 ...
FAIL included=2 ignored=1 missing=1 forbidden=1
[missing] "dist/keep.wasm"
[reason] "dist/keep.wasm" blocked_by_ignored_parent path="dist/keep.wasm" parent="dist" via ".gitignore":1 "dist/"
[forbidden] "app/.env" matched ".env"
```

这里的 `FAIL` 是样例刻意触发的清单判定。第 1 行 `dist/` 阻止第 2 行的反选生效，同时清单中混入了 `app/.env`。SDK 示例打印报告后正常结束。实际在 CI 中运行 `verify` 时，清单违规返回 2，只有 0 表示放行。

## 覆盖率如何解读

在 Git 检出目录根部执行 `node scripts/coverage.mjs`。脚本将当前工作树的 MoonBit 源文件和包清单复制到独立临时目录，运行 `moon test --target js --enable-coverage --deny-warn`，再用 `moon coverage report -f summary` 生成全仓及两个包的报告。旧目录中的跟踪文件可能冲突，因此每次都重新采集，结束后清理。CI 将表格和逐文件明细写入 GitHub Actions 任务摘要。

| JS 单测行覆盖范围 | 0.1.33 | 0.1.34 | 0.1.37 | 0.1.38 | 0.1.39 | 保护条件 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 核心库 | 1,886/1,987 (94.92%) | 1,904/1,987 (95.82%) | 2,028/2,116 (95.84%) | 2,031/2,116 (95.98%) | 2,031/2,116 (95.98%) | 低于 94% 失败 |
| CLI 包 | 72/602 (11.96%) | 359/616 (58.28%) | 397/655 (60.61%) | 526/844 (62.32%) | 537/865 (62.08%) | 报告 |
| 全仓 | 1,958/3,570 (54.85%) | 2,263/3,584 (63.14%) | 2,425/3,752 (64.63%) | 2,558/3,962 (64.56%) | 2,569/3,983 (64.50%) | 报告 |

核心库下限从 0.1.34 起设为 94%。判定直接使用命中行数和总行数，显示百分比的舍入不影响结果。测试失败、报告无法解析或分母为零也会阻止检查通过。本地将脚本副本的阈值临时调到 96% 验证了失败路径。

全仓统计包括 CLI、示例、基准及差异测试驱动。单独启动的示例、CLI 和真实 Git 子进程不计入进程内单测覆盖率。CLI 主入口、异步写出和 Node.js 主机行为另由 `node scripts/verify_cli.mjs` 检查。

## 0.1.37 目录内容和缺失证据 · 2026-12-21

按 [README](../README.md#检查目录内容并解释缺失) 构建 CLI。把 `{"required":["dist/**"]}` 保存为扫描目录外的策略文件。若目录内仅有名为 `dist` 的普通文件，默认仍返回 0。开启 `--strict-contents` 后返回 2，换成空目录仍返回 2，加入未被忽略的 `dist/app.js` 后返回 0。严格检查仅作用于必需模式。

Codex 辅助实现 [MoonBit 缺失证据索引](../manifest_explain.mbt)和测试。运行 `moon test --target wasm-gc --deny-warn`、`moon test --target js --deny-warn` 验证分批与整份报告、目录和文件冲突、大小写折叠、Unicode 以及末批失败。执行 `moon build --target js --release --deny-warn` 后运行 `node scripts/verify_cli.mjs`。真实目录用例核对规则文件、行号和父目录，检查去除 `missing_details` 后默认报告保持一致。SDK 只依据调用方提供的快照解释，无法从筛选后的文件列表还原被排除的路径。

Windows 本地使用 moonc v1.0.0-rc1+3c0520448、Node 24.21.0、Git 2.54.0。Wasm GC 111/111、JS 133/133、三组双后端示例、45 个 CLI 场景、README、许可与清单检查通过。Git 对照覆盖 25 个固定场景、128 条路径，三个种子共 8,064 次判定无差异。五个命令的 26 组原有用法分别按默认、JSON、忽略大小写加 JSON、扁平模式加 JSON 运行，104 组标准输出、标准错误和退出码与 0.1.36 一致。JS 单测行覆盖率为根包 95.84%、CLI 60.61%、全仓 64.63%。

## 0.1.36 CI 重复参数检查 · 2026-12-21

在含 `test.key` 的目录中，旧规则忽略 `*.key`，新规则为空。`diff --deny-include "*.key"` 报告一项风险并返回 2。0.1.35 追加第二个 `--after` 指向旧规则时，风险数变为零并返回 0。现在重复指定快照、目录、作用域或规则来源会返回 1，标准错误指出参数名，标准输出为空。严格审计也不能用第二个规则文件名覆盖第一个。CI 应把所有非零退出码视为失败。

Codex 辅助实现[参数检查](../cmd/main/main.mbt)和[同值、异值及合法重复输入测试](../cmd/main/duplicate_options_wbtest.mbt)。用 `moon test --target js --deny-warn` 运行单测，再用 `moon build --target js --release --deny-warn` 和 `node scripts/verify_cli.mjs` 复现。真实目录测试还核对交错传入多条保护规则时仍报告三项风险，损坏的规则文件仍报出行号。

Windows 本地使用 moonc v1.0.0-rc1+3c0520448、Node 24.21.0、Git 2.54.0。Wasm GC 106/106、JS 128/128、三组双后端示例、42 个 CLI 场景、README、许可与清单检查通过。Git 对照覆盖 25 个固定场景、128 条路径，三个种子的 8,064 次判断无差异。另将五个命令的 21 组参数分别按默认、JSON、忽略大小写加 JSON、扁平模式加 JSON 运行，84 组标准输出、标准错误和退出码与 0.1.35 一致。JS 单测行覆盖率为根包 95.82%、CLI 60.71%、全仓 63.53%。

## 0.1.35 Windows 上的 Git 文件名识别 · 2026-12-21

在普通 Windows 临时目录中先创建 `.GIT` 再初始化 Git 仓库。根 `.GITIGNORE` 写入 `*.log`，子目录 `pkg/.GitIgnore` 写入 `!keep.log`。旧版漏读两份规则且包含 `.GIT/config`。修复后 `build.log`、`pkg/drop.log` 被忽略，`pkg/keep.log` 被保留，Git 元数据不进入任何输出组。扫描时按文件系统识别规则名，和路径匹配的大小写选项分开。Linux 仍按精确拼写发现和排除条目。

Codex 辅助编写了 [MoonBit 扫描逻辑](../cmd/main/scan_names.mbt)及[回归测试](../cmd/main/scan_names_wbtest.mbt)。运行 `moon build --target js --release --deny-warn` 后执行 `node scripts/verify_gitignore.mjs`。该脚本分别开启、关闭 `core.ignoreCase`，将 `filter` 和 `explain` 与真实 Git 逐条对照，另核对元数据跳过和 `verify` 的清单结果。跳过元数据属于 CLI 的扫描约定。

本地 Windows、moonc v1.0.0-rc1+3c0520448、Node 24.21.0、Git 2.54.0。Wasm GC 106/106、JS 125/125、三个双后端示例、40 个 CLI 场景、README、许可和发布清单检查通过。固定 Git 对照 25 个场景、128 条路径，三个种子共 8,064 次判定无差异。常规命名下另用 15 组参数组合四种输出或匹配设置，60 组标准输出、标准错误及退出码与 0.1.34 一致。JS 单测行覆盖率为根包 95.82%、CLI 59.84%、全仓 63.39%。

## 0.1.34 CLI 边界和持续覆盖率检查 · 2026-12-18

本轮按参赛者要求保持 CLI 输出兼容。Codex 辅助将五个命令的参数处理或结果准备与输出分开，在 [MoonBit 命令测试](../cmd/main/commands_wbtest.mbt) 中检查冲突、缺值、子目录反选、审计和读取失败。[暂存测试](../cmd/main/spool_wbtest.mbt) 覆盖 512 条分批、跨磁盘块的 UTF-8 和风险报告分组。CLI 端到端测试模拟输出断开与暂存写入失败，检查退出码、标准错误和暂存清理。

Windows 本地使用 moonc v1.0.0-rc1+3c0520448、Node 24.21.0、Git 2.54.0。Wasm GC 106/106、JS 120/120，双后端构建和三个 SDK 示例通过。CLI 40 个场景、README 示例及许可证检查通过。固定 Git 对照 23 个场景、118 条路径及三个种子的 8,064 次判断均无差异。另对照 0.1.33，19 组参数分别运行文本、JSON 和忽略大小写的 JSON 模式，57 组标准输出、标准错误和退出码一致。

见[覆盖率口径及复现方法](#覆盖率如何解读)。

## 0.1.33 分块编译与作用域复用 · 2026-12-18

按参赛者指定的大型规则集方向，Codex 辅助编写了[分块编译和共享组装](../chunked_rules.mbt)，并执行新旧版对照。64 MiB 输入下发现 JS 切片仍会保留大块文本，复制短规则后复测。详见[真实目录样本与局限](architecture.md#批量规则文件读取)。

在 Windows、moonc v1.0.0-rc1+3c0520448、Node 24.21.0 和 Git 2.54.0 上执行 [README 验证流程](../README.md#完整验证与复现)。Wasm GC 106/106、JS 111/111，三个 SDK 示例在双后端运行成功。CLI 38 个场景通过，新增单字节读取和多种错误同时出现时的优先级验证。README 示例、Apache-2.0 正文、发布清单检查通过。固定 Git 对照 23 个场景、118 条路径及下方三个种子的 8,064 次判定均无差异。

另用 13 组 CLI 参数分别检查文本、JSON 和忽略大小写的 JSON 输出，覆盖五个命令及错误输入。39 组结果与 0.1.32 的标准输出、标准错误、退出码一致。JS 单测行覆盖率为根包 1,886/1,987，全仓 1,958/3,570，独立 CLI 子进程未计入。

## 0.1.32 固定种子 Git 对照 · 2026-12-18

本次用 Codex 辅助编写 [MoonBit 生成器](../dev/git_parity)、缩小差异案例并运行真实 Git 对照。参赛者指定固定种子、保留回归用例和兼容既有接口。在仓库根目录运行 [README 完整命令](../README.md#完整验证与复现)，也可在构建 JS 后用 `node _build/js/release/build/dev/git_parity/git_parity.js 42` 单独重放。

| 种子 | 0.1.31 差异数 | 0.1.32 差异数 |
| --- | ---: | ---: |
| 20261218 | 34 | 0 |
| 42 | 33 | 0 |
| 314159 | 27 | 0 |

每个种子对 1,344 条路径分别开启和关闭 Git 大小写折叠，三组共 8,064 次判断。旧版差异全部出现在开启折叠时。例如 `[A].txt` 误排除了 `a.txt`，而 `[!A].txt` 误保留了它。解决时区分字符类单项、范围和转义字母，同时核对审计和缓存。见[回归用例](../git_case_test.mbt)。额外运行种子 1、2147483646、123、54321、1067、58765 和 9999999，亦未发现差异。结论仅覆盖[声明范围和受测组合](../README.md#git-兼容范围与验证)。

Windows 本地环境同下方基线。Wasm GC 101/101，JS 106/106，双后端构建及三个示例通过。CLI 36 个场景、固定 Git 对照 23 个场景共 118 条路径、README 示例及许可校验通过。独立 JS 单测覆盖率为根包 1,838/1,938（94.8%）、全仓 1,909/3,535（54.0%），全仓分母包含单独运行的差异测试驱动。

## 0.1.31 发布清单检查 · 2026-12-18

在 0.1.31 源码根目录执行 [README 完整验证](../README.md#完整验证与复现)，再运行下列命令，检查当前目录的发布清单。干净检出的预期结果为 `passed: true`、空的 `missing` 和 `forbidden`。实际条目总数随工作目录变化。

```sh
node _build/js/release/build/cmd/main/main.js verify . --policy docs/release-policy.json --json
```

- [SDK 用例](../manifest_test.mbt)验证根目录锚定、分层反选、目录剪枝、分批与单次报告的一致性。[CLI 场景 33–36](../scripts/verify_cli.mjs)覆盖缺失与违规并存、修复后放行、无效输入和跨批次的多字节路径。范围和退出码见 [verify](../README.md#发布清单检查)。
- 本地 Windows 环境与下方基线相同。Wasm GC 96/96，JS 101/101，三个 SDK 示例在两个后端通过。CLI 36 个场景，Git 22 个场景、112 条路径通过。README 示例及许可校验通过。
- 使用[独立 JS 覆盖率命令](#覆盖率如何解读)，根包 1,829/1,931（94.7%），全仓 1,900/3,428（55.4%）。单独运行的 CLI 端到端验证未计入。
- 本次继续由 Codex 辅助实现、测试与记录。采用清单检查与变更检查并存的设计，避免依赖旧规则才能发现一直被纳入的禁止文件。复测时将清单夹具与原有 Diff 夹具隔离，避免复用已有的 LICENSE 导致缺失场景失真。

## 0.1.30 历史基线

验证基线为 [v0.1.30 · 53856ef](https://github.com/Novanke/sievepath/tree/v0.1.30)，对应 [Mooncakes 0.1.30](https://mooncakes.io/docs/Novanke/sievepath@0.1.30)。以下表格仅用于回溯旧版，请以[当前验收速查](#v0139-验收速查)为准。

### 先看一次发布检查

准备 MoonBit（moonc ≥ 1.0.0-rc3）、Node.js ≥ 22.16 和 Git。已在源码根目录时只需执行最后一行。

```sh
git clone --branch v0.1.30 https://github.com/Novanke/sievepath.git
cd sievepath
moon run examples/impact_sdk --target wasm-gc --release --deny-warn
```

查看第一段输出 `Git Pruning Rule Impact`。六条路径中，`tests/output.snap` 新增忽略，`dist/manifest.json` 重新纳入，其余四条不变。JSON 的 `before` 和 `after` 给出各自的规则和来源。评审可据此检查一次改动是否意外改变了发布清单。

### 0.1.30 六项证据

| 验收项 | 证据与边界 | 如何核对 |
| --- | --- | --- |
| MoonBit 为主 | 标签内有 48 个 MoonBit 源文件，含测试、示例和工具。核心匹配与求值见 [matcher.mbt](../matcher.mbt)、[engine.mbt](../engine.mbt)。[moon.mod](../moon.mod) 无第三方包依赖 | `moon version --all`、`moon check --target js --deny-warn` |
| 公开与可追踪 | [提交历史](https://github.com/Novanke/sievepath/commits/v0.1.30/)及 [Windows、Ubuntu CI](https://github.com/Novanke/sievepath/actions/runs/49466255211) | 完整克隆后执行 `git log --oneline v0.1.30` |
| 能够运行 | [安装与完整命令](../README.md#完整验证与复现)、[三个 SDK 示例](../examples)、[CI 配置](../.github/workflows/ci.yml) | 按下表验证，CLI 脚本需先构建 JS |
| 本期实质工作 | 2026-12-02 至 12-15 共 43 次提交，覆盖匹配、解释、审计、影响分析和缓存。见[版本记录](../CHANGELOG.md) | `git rev-list --count v0.1.30`，安装时在消费工程运行 `moon add Novanke/sievepath@0.1.30` |
| 开源合规 | [Apache-2.0 全文](../LICENSE)、[实现与参考范围](../README.md#相关工具与实现来源) | `node scripts/verify_readme.mjs` 检查许可证摘要、清单声明及示例 |
| AI 可解释 | [AI 参与和技术决策](AI_USAGE.md)记录开发分工、错误案例及复核方法 | 运行下表 Git 对照，结合 [audit_test.mbt](../audit_test.mbt) 检查规则顺序 |

### 2026-12-18 本地复测

Windows，moon 0.1.20261126，moonc 1.0.0-rc1+3c0520448，Node.js 24.21.0，Git 2.54.0.windows.1。文件数可在标签检出目录用 PowerShell 执行 `(git ls-files '*.mbt').Count`。

| 检查 | 复现方式 | 结果 |
| --- | --- | --- |
| 格式、接口 | `moon fmt --check`、`moon info`、`git diff --exit-code -- '*.mbti'` | 无接口差异 |
| 检查、测试、构建 | 按 [README 命令组](../README.md#完整验证与复现) 分别运行 check、test 和 release build，开启 `--deny-warn` | Wasm GC 86/86，JS 91/91，构建通过 |
| 示例 | 将上方命令的示例分别换成 `filter_sdk`、`audit_sdk`、`impact_sdk`，目标分别选 `wasm-gc` 和 `js` | 六次运行通过。审计样例刻意包含一条错误和两条警告 |
| CLI 与文档 | `node scripts/verify_cli.mjs`、`node scripts/verify_readme.mjs` | 32 个端到端场景通过，README 示例及许可校验通过 |
| Git 对照 | `node scripts/verify_gitignore.mjs` | 22 个场景、112 条路径通过。平台相关用例数可能不同 |
