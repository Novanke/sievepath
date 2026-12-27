# SievePath 更新记录

按用户可见的变化整理。各阶段链接指向对应的源码差异。完整历史见 [主分支提交记录](https://github.com/Novanke/sievepath/commits/main/)。

## 0.1.39 · 2026-12-27

- 修复全局帮助参数放在检查命令前导致 CI 跳过检查并返回成功的问题。此类调用现在返回 1，标准输出为空。
- `filter`、`explain`、`audit` 拒绝空字符串位置参数。Windows 的 `--ignore-name` 拒绝通配符、盘符冒号和其他非法字符，避免严格审计因文件名无效而读到零条规则。
- `filter` 和 `explain` 混用两种规则来源时，向标准错误提示 `--rules` 的优先级。标准输出、退出码及 `verify` 的互斥约束保持原样。

## 0.1.38 · 2026-12-24

- 新增 `demo --html` 与分命令帮助。同一批 12 个文件可切换查看修复前后的三处变化。实际目录使用 `verify --html`，可搜索、查看规则来源及建议、打印报告。详见[离线清单报告](docs/release-review.md)。
- HTML 采用新文件写出，拒绝覆盖和写入被检查的目录。每类最多展示 150 项。文本与 JSON 保留完整结果。SDK 公开函数签名保持不变。
- 适配 MoonBit 1.0.0-rc3 的接口文件与私有字段检查。`ImpactGuard`、`ManifestPolicy`、`RuleCache` 以不透明类型导出，调用方继续使用原有构造函数与方法。
- 用真实 Git 对照规则来源与行号，并重放演示中的规则改动。两个 SDK 后端复用固定用例。清单真值表独立验证 864 组状态。

## 0.1.37 · 2026-12-21

- 新增可选的 `verify --strict-contents`，避免同名普通文件满足 `dist/**` 等目录内容要求。默认匹配、禁止模式和退出码不变。
- 新增 `verify --explain` 及 [MoonBit SDK](manifest_explain.mbt) 对应接口。可在一次扫描中区分精确路径缺失、同名目录、规则忽略与父目录剪枝，并标明规则来源与行号。见[用法](README.md#检查目录内容并解释缺失)。

## 0.1.36 · 2026-12-21

- 修复重复指定规则来源、比较快照、目录或作用域时，后一个值覆盖前一个值导致 CI 误放行的问题。重复单值选项返回 1，不输出报告。有效输入的报告格式和策略命中退出码保持不变。
- 保留多条保护模式、多目标审计及各命令原有的开关规则。新增 [MoonBit 参数测试](cmd/main/duplicate_options_wbtest.mbt) 和[真实目录回归](scripts/verify_cli.mjs)。

## 0.1.35 · 2026-12-21

- 修复 Windows 在不区分大小写的目录中漏读 `.GITIGNORE` 和 `.GitIgnore` 的问题。实际规则来源保留磁盘拼写，Linux 与自定义规则文件名继续精确匹配。
- Windows 扫描跳过 `.git` 的大小写变体，涵盖目录和工作树指针文件，并拒绝将其用作 `--ignore-name`。新增[真实 Git 对照](scripts/verify_gitignore.mjs)和[扫描回归用例](cmd/main/scan_names_wbtest.mbt)。

## 0.1.34 · 2026-12-18

- 将 CLI 参数检查、策略加载及审计和解释的结果准备与输出分开，新增 MoonBit 单测，覆盖参数冲突、读取失败、作用域和暂存分批边界。CLI 端到端测试增加输出断开及写盘失败检查。
- Windows 与 Ubuntu CI 自动报告核心库、CLI、全仓 JS 单测行覆盖率，核心库下限为 94%。详见[验收记录](docs/acceptance.md#覆盖率如何解读)。

## 0.1.33 · 2026-12-18

- `filter`、`verify`、`audit` 和两种 `diff` 改为分块编译规则。长注释可跨块跳过，仍校验全部字节。作用域对比共享未修改的模式，保留两侧独立的编号和来源。
- SDK 新增 `RuleSet::from_chunks` 与 `RuleSet::compose_shared`。参见[使用说明](README.md)和[大目录实测](docs/architecture.md#批量规则文件读取)。

## 0.1.32 · 2026-12-18

- 修复 Git 模式忽略大小写时，字符类中的单个大写字母及反斜杠转义的大写字母导致的误筛。同步修正审计中的规则遮蔽、重复和目录覆盖判断。通用 Glob、扁平模式与发布策略模式保持原有语义。
- 新增[可重放的 Git 差异测试](dev/git_parity)，CI 在两种大小写配置下逐条比较生成的文件清单与真实 Git，并保留精简后的 [SDK](git_case_test.mbt) 和 [CLI](scripts/verify_gitignore.mjs) 回归用例。

## 0.1.31 · 2026-12-18

- 新增 [发布清单检查](README.md#发布清单检查)。`verify` 根据当前纳入的普通文件检查必需和禁止模式，支持 JSON 策略、文本和 JSON 报告。发现违规返回 2，配置或输入错误返回 1。
- 双后端 SDK 新增 `ManifestPolicy::verify` 和 `verify_batches`。按批累计匹配状态，读完所有批次再判断缺失。已有 `diff` 与 `ImpactGuard` 仍只检查发生变化的路径。

## [0.1.30](https://github.com/Novanke/sievepath/compare/v0.1.29...v0.1.30) · 2026-12-15

- CLI 在输出前拒绝含非法 UTF-8 或 NUL 的规则文件。分块读取时允许合法字符跨块，也保留合法编码的替换字符 U+FFFD。
- 修正重复规则的删除建议。`*.log`、`!keep.log`、`*.log` 依次出现时，末条会覆盖中间的反选。审计提示保留末条，以免清理后意外纳入 `keep.log`。

[复现实测](docs/acceptance.md) · [Mooncakes](https://mooncakes.io/docs/Novanke/sievepath@0.1.30)

## [0.1.23–0.1.29](https://github.com/Novanke/sievepath/compare/v0.1.22...v0.1.29)

- 对齐 Git 独立多星号路径段、字符类和制表符的处理，保留通用 Glob 的匹配语义。
- 增加通配目录下的不可达反选诊断和多项目独立审计。修正字符范围与字面连字符的区分。
- 增加 RuleCache 以复用未修改的规则文件，提供独立快照。ImpactGuard 可在 CI 中检测关键路径意外纳入或排除，并检查无效路径。

## [0.1.15–0.1.22](https://github.com/Novanke/sievepath/compare/v0.1.14...v0.1.22)

- Diff 支持在原有规则树中替换指定作用域的规则，分批计算新旧结果。
- 单路径 Explain 缩小保留的规则集合。Audit 按作用域、模式和目录筛选候选，分块写出大型诊断报告。
- 补充 CLI 缺失参数检查及 README 可执行示例验证。

## [0.1.7–0.1.14](https://github.com/Novanke/sievepath/compare/v0.1.6...v0.1.14)

- 批量筛选复用父目录判定，分批求值并写出结果，减少大目录和稀疏目录的暂存开销。
- Explain 跳过无关路径的缓存，按作用域编译规则，逐文件、分块读取 UTF-8 文本。

## [0.1.0–0.1.6](https://github.com/Novanke/sievepath/compare/v0.1.0...v0.1.6)

- [初版](https://github.com/Novanke/sievepath/tree/v0.1.0)提供滚动动态规划匹配、多级求值、父目录剪枝、决策解释、静态审计、影响对比、离线 CLI 和三个 SDK 示例。
- 0.1.1 恢复 Apache-2.0 标准许可全文。后续修正末尾 `/**`、BOM、命名字符类、UTF-8 通配及 POSIX 文件名字面反斜杠的处理。
