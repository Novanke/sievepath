# 在打包前查清漏发和误发

0.1.38 新增离线 HTML、内置演示和分命令帮助。SDK 公开函数签名和原有清单格式与 0.1.37 一致。三个不透明类型的声明变化见[工具链兼容性](acceptance.md#工具链兼容性)。

## 先看一个失败案例

在源码根目录运行。需要 [README 中的环境](../README.md#环境要求)，上级目录可写，目标文件尚不存在。

```sh
moon build --target js --release --deny-warn
node _build/js/release/build/cmd/main/main.js demo --html ../walkthrough.html
```

1. 在浏览器打开 `walkthrough.html`。选择 `dist/app.js`，能看到 `.gitignore` 第 1 行的 `dist/` 排除了父目录，即使下一行反选该文件也没有用。
2. 切换「禁止」或搜索 `.env`。两个已纳入的文件命中禁止模式。禁止模式负责报告风险，不会自行删除文件。
3. 切到「修复后」。将 `dist/` 改为 `dist/**`，保留 `!dist/app.js`，补上 `.env` 和 `*.key`。重新纳入 1 个文件，排除 2 个文件，其余 9 个保持原判。若目标还有多层父目录，需逐层检查剪枝。

| 同一组 12 个文件 | 纳入 | 忽略 | 未满足的必需模式 | 禁止文件 |
| --- | ---: | ---: | ---: | ---: |
| 修复前 | 7 | 5 | 1 | 2 |
| 修复后 | 6 | 6 | 0 | 0 |

`demo` 用 SDK 在内存中比较两套规则，退出码 0 表示示例运行完成。它不会修改目录，也不能代替 CI 的 `verify`。只看终端结果可以省略 `--html`。

## 用实际目录检查

```sh
node _build/js/release/build/cmd/main/main.js verify --help
node _build/js/release/build/cmd/main/main.js verify . --policy docs/release-policy.json --strict-contents --explain --json --html ../release-review.html
```

将 `.` 和[示例策略](release-policy.json)替换为待打包目录和自己的策略。报告含本轮统计和判定依据。真实目录每次检查只生成一个快照。修改规则后换一个文件名重跑。要计算任意两套规则的路径变化，请用 [diff](../README.md#离线命令行工具cli)。

- 退出码 0 表示清单满足策略，2 表示存在缺失或禁止文件。两种情况都可生成报告。输入或写出错误返回 1。CI 应以进程退出码为准。
- `--html` 可与 `--json` 和 `--explain` 组合。报告总会包含可用的缺失原因，只有显式添加 `--explain` 时标准输出才增加这些字段。精确路径可追到规则、目录或缺失状态。通配模式没有匹配项时不猜测唯一原因。
- HTML 每类最多展示前 150 项，搜索作用于这些项。单个文本字段超过 512 个 Unicode 标量时会明确标记截短。完整清单、顺序与数量以终端或 JSON 为准。打印当前状态会展开该状态下所有已展示诊断，即使此前做了筛选。
- 报告是单个离线文件。禁用脚本时仍可阅读全部已展示证据。报告包含路径、策略名及命中的规则原文，分享前请脱敏。检查只依据文件名和路径，不判断文件内容是否敏感，也不保证外部打包器遵循相同规则。
- 使用扫描树外、已存在且可写的受信目录。目标需以 `.html` 结尾，文件系统需支持硬链接。工具先在同一父目录写完暂存文件，再以不覆盖方式链接到目标名。输出失败时检查错误信息。强制终止可能留下 `.sievepath-review-*` 目录。避免运行中并发改名或替换目录。
- `verify --help` 等帮助命令单独使用。混入实际检查参数会报错，避免误跳过校验。

## 怎样独立验证

先构建上面的 JS 产物，然后在仓库根目录执行。

```sh
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
node scripts/verify_cli.mjs
node scripts/verify_gitignore.mjs
node _build/js/release/build/dev/git_parity/git_parity.js 20261218
node _build/js/release/build/dev/git_parity/git_parity.js 42
node _build/js/release/build/dev/git_parity/git_parity.js 314159
```

| 要排除的错误 | 独立依据 |
| --- | --- |
| 判定正确，解释指向错误行 | [固定种子对照](../dev/git_parity/main.mbt)独立读取 Git 的普通结果和 `-v -n -z` 证据。普通结果判断是否忽略，详细结果核对文件和行号，包括反选以及未命中时的空来源。3 个种子 × 1,344 个文件 × 2 种大小写设置，共 8,064 组。Git 不验证 SievePath 自定义的整条解释链。 |
| 检查器和示例重复同一种判断错误 | [清单真值表](../manifest_oracle_test.mbt)从目录、许可证、禁止文件、规则、剪枝和严格模式这六个条件直接推导预期值。864 种组合检查缺失顺序、原因、禁止命中、计数及通过状态。推导预期值时不调用匹配器。 |
| 屏幕上展示的规则改动与真实结果不符 | [Git 反查](../scripts/verify_gitignore.mjs)从演示页面提取修改前后规则，写入带 12 个实际文件的临时仓库。以 `git ls-files --others --exclude-standard -z` 枚举两次，核对变化路径、方向和终端统计。 |
| 写报告意外改变流水线结果 | [CLI 回归](../scripts/verify_cli.mjs)逐字比较启用报告前后的标准输出，覆盖通过、违规、重复选项、写出失败、扫描目录保护和 1,024 个禁止文件。 |

这些用例只覆盖[已声明的兼容范围](../README.md#git-兼容范围与验证)，不代表支持所有 Git 配置或任意文件系统。

## 0.1.38 本地复核

Windows 环境使用 `moonc v1.0.0-rc1+3c0520448` 和 `v1.0.0-rc3+59b6157b9`，另有 Node.js `v24.21.0` 和 Git `2.54.0.windows.1`。更多复核入口见[验收表](acceptance.md)。

- 双后端均通过检查、发布构建和 3 个 SDK 示例。Wasm GC 通过 113 项测试，JS 通过 138 项测试。JS 根包行覆盖 2,031 / 2,116，计 95.98%。独立启动的 47 个 CLI 场景单独计数。
- 两个后端还在内存中运行同一套 [26 个固定场景](../dev/git_cases/main.mbt)，各核对 134 个文件的批量筛选、单点匹配和解释。含制表符及字面反斜杠的三个场景在 Windows 仅做内存测试。
- Windows 真实 Git 固定场景共 25 个、128 条路径。三个种子共 8,064 组判定和规则来源对照，差异为 0。另以种子 42 做负对照，仅在测试进程内把两种大小写模式下首个有来源的 Git 行号分别替换成 999999。两次均检出 1 条差异，程序非零退出。
- 本机将报告功能分支与 v0.1.37 在同一份目录上运行。48 组原有调用的标准输出、错误输出和退出码一致。另有 15 组成功写出 HTML 的调用也保留原结果。这个抽样不包含新增的帮助输出。
- Chrome 在 320 至 1,280 像素的六种视口宽度下无页面横向溢出。另检查了搜索、切换示例、打印、禁用脚本、超长名称、特殊字符和离线加载。以上是本机验证，未实测其他浏览器和移动设备。
