# 参与 SievePath

欢迎提交能复现的路径误筛、文档勘误、测试和代码。第一次参与可以从一个文件的保留或忽略结果开始。只提交最小复现也有帮助。

## 选择反馈入口

- [Git 判定差异](https://github.com/Novanke/sievepath/issues/new?template=01-git-parity.yml)适用于同一条路径被 Git 和 SievePath 作出不同判定的情况。
- [一般故障](https://github.com/Novanke/sievepath/issues/new?template=02-bug.yml)适用于 SDK、CLI、安装、性能、文档或平台问题。
- [功能建议](https://github.com/Novanke/sievepath/issues/new?template=03-feature.yml)适用于现有命令或 API 难以完成的任务。可先看[开发路线图](ROADMAP.md)。

提交前请搜索[已有问题](https://github.com/Novanke/sievepath/issues)。公开材料请使用虚构路径，删去凭据、内部仓库名、个人目录及真实业务数据。不要上传整个工作区。

## 如何复现路径误筛

在空的临时 Git 仓库中只保留相关的规则文件和目标路径。用下面的目录举例，两个文件都可以为空。

```text
.gitignore
dist/
  keep.wasm
  drop.wasm
```

根目录的 `.gitignore` 内容如下。

```gitignore
dist/**
!dist/keep.wasm
```

在示例仓库根目录逐条运行，观察每条命令的退出码。

```sh
git check-ignore --no-index -q -- dist/keep.wasm
git check-ignore --no-index -q -- dist/drop.wasm
git check-ignore --no-index -v -- dist/keep.wasm dist/drop.wasm
```

在没有其他忽略来源干扰时，前两条依次返回 1（保留）和 0（忽略）。第三条用于定位规则。它也可能打印以 `!` 开头的反选规则，不能仅凭有输出就认定文件被忽略。将首行改为 `dist/` 后，父目录会被剪枝，两个文件都应被忽略。

在 SievePath 源码根目录构建后，用 `node _build/js/release/build/cmd/main/main.js explain <示例仓库路径> dist/keep.wasm --json` 对照。请保留规则的相对位置、顺序、尾随空格和转义。报告大小写问题时附上 `git config --get core.ignoreCase` 的值及是否启用 `--case-insensitive`。先核对 [Git 兼容范围](README.md#git-兼容范围与验证)，通用 Glob、清单策略和 `--flat` 有各自的语义。

## 本地开发

准备 moonc 1.0.0-rc3 或更高版本、Node.js 22.16 或更高版本及 Git。提交代码时可从自己的 Fork 建分支，向 `Novanke/sievepath` 的 `main` 发起 Pull Request。以下命令均在源码根目录执行。

```sh
moon version --all
node --test scripts/check-version.test.mjs
node scripts/check-version.mjs
node --version
git --version
moon fmt --check
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
moon build --target js --release --deny-warn
node _build/js/release/build/cmd/main/main.js diff --dir examples --scope filter_sdk --before examples/cli/before.ignore --after examples/cli/after.ignore --json
```

最后一条命令只应重新纳入 `filter_sdk/main.mbt` 并新增忽略 `filter_sdk/moon.pkg`。其他示例目录保持原判定。

## 按改动选择验证

| 改动 | 从哪里开始 | 重点验证 |
| --- | --- | --- |
| 路径、模式或 Git 判定 | [匹配器](matcher.mbt)、[求值引擎](engine.mbt) | 保留最小失败用例，运行 `node scripts/verify_gitignore.mjs` 和下方种子重放 |
| 解释、审计或清单 | [解释测试](explain_test.mbt)、[审计测试](audit_test.mbt)、[清单测试](manifest_test.mbt) | 同时断言路径结果、规则来源、顺序和边界输入 |
| 命令行或文件读取 | [命令测试](cmd/main/commands_wbtest.mbt)、[暂存测试](cmd/main/spool_wbtest.mbt) | 重新构建 JS 后运行 `node scripts/verify_cli.mjs`，核对两种输出、退出码和清理行为 |
| README 或示例 | [示例目录](examples)、[使用说明](README.md) | 运行 `node scripts/verify_readme.mjs`，逐条试用涉及的示例，检查相对链接 |

重放一次生成目录的 Git 对照测试可用下列命令。若失败，保留失败种子和大小写模式，并缩小成一个可读的回归用例。

```sh
node _build/js/release/build/dev/git_parity/git_parity.js 42
```

修改公开接口时运行 `moon info`，检查 `git diff -- '*.mbti'` 并随代码提交预期的生成文件。准备合并前参照 [完整验证与复现](README.md#完整验证与复现)。[CI](.github/workflows/ci.yml) 在 Ubuntu 与 Windows 验证，`node scripts/coverage.mjs` 检查核心库 JS 单测行覆盖率是否达到 94%。

## 提交说明

请让每个 PR 聚焦一个问题，说明受影响的调用方、修改前后的行为、验证命令及仍未验证的平台。性能改动请附相同输入下的耗时、峰值内存和输出对照。若使用 AI 辅助，可参照[项目实践](docs/AI_USAGE.md)说明使用环节和验证依据。

项目采用 [Apache-2.0](LICENSE)。引用外部代码或样例时请注明来源和许可，保留必要的归属信息。请勿提交凭据、构建产物或测试临时目录。
