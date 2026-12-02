# sievepath 架构与算法说明

## 1. 无回溯灾难匹配引擎（`matcher.mbt`）

朴素的递归回溯 Glob 匹配在面对包含多个通配符的不匹配输入（如 `a*a*a*...*b` 匹配长串 `aaaa...` 或 `**/x/**/x/**/y` 匹配深层路径）时会发生指数级时间退化。

`sievepath` 在两个层级均采用**滚动布尔动态规划（Thompson NFA 状态前沿）**：
- **段内匹配 `match_segment_atoms`**：状态数为 `|atoms| + 1`，每消费一个输入字符推进一次状态转移并执行一趟线性 `AnySeq`（`*`）$\varepsilon$-闭包。时间复杂度严格为 $O(|P_{\text{seg}}| \cdot |S|)$，额外空间为 $O(|P_{\text{seg}}|)$。
- **路径段匹配 `match_path_segments`**：状态数为 `|pat_segs| + 1`，将 `GlobStar`（`**`）视为匹配 0 个或多个路径段的 $\varepsilon$-转移。时间复杂度严格为 $O(|P_{\text{segs}}| \cdot |T_{\text{segs}}| \cdot C_{\text{seg}})$。

编译期同时折叠连续 `*` 与连续 `**/**`，保持模式表示规范化且降低状态数。

## 2. 作用域级联与双求值语义（`engine.mbt`）

- **稳定深度级联**：`RuleSet::from_files` 对传入的多个规则文件按 `scope_dir` 深度升序进行稳定插入排序（根目录规则在前，深层子目录规则在后并拥有更高优先级；同深度保持调用方顺序）。
- **作用域严格性**：目录 `a/b` 中的规则仅作用于严格子路径 `a/b/...`，不作用于目录 `a/b` 自身。
- **父目录剪枝模式（`prune_ignored_dirs = true`，默认）**：按从外到内顺序先评估所有祖先目录（以 `is_dir = true`）。一旦某个祖先目录被最终裁定为 `Ignored`，立即短路返回 `BlockedByIgnoredParent`，这与 Git 遍历行为一致，同时允许文件树扫描器通过 `should_enter_dir` 安全跳过整棵子树。
- **扁平模式（`prune_ignored_dirs = false`）**：按规则顺序统一评估目标及其祖先上的忽略规则，允许后续 `!` 否定规则直接放行已被忽略目录内的特定子文件（贴合 `.dockerignore` 及打包清单场景）。

## 3. 静态规则审计（`audit.mbt`）

静态审计在不扫描磁盘的前提下分析规则集自身，覆盖 7 类诊断：
1. `SyntaxError`（Error）：未闭合字符类、空字符类、反向区间 `[z-a]`、孤立尾反斜杠、空模式。
2. `UnreachableNegation`（Error）：在父目录剪枝模式下，提取否定规则所在作用域及其锚定前缀中的全部确定性字面祖先目录；若任一祖先目录最终被忽略，则该否定规则必然不可达，并指向阻断规则。
3. `ShadowedRule`（Warning）：同作用域中某规则被后续更宽泛或反向同名规则完全覆盖。
4. `DuplicateRule`（Warning）：同作用域内紧邻前一条激活规则的重复定义。
5. `BroadWildcard`（Warning）：出现匹配一切的通配忽略规则（`*` / `**`）且后续没有任何 `!` 白名单规则。
6. `BackslashPathSeparator`（Warning）：反斜杠后紧跟普通字母/数字，提醒跨平台路径分隔符应使用 `/`。
7. `RedundantNegation`（Info）：覆盖作用域内不存在任何前置忽略规则的孤立否定规则。

## 4. 边界约定

- 路径规范化统一将 `\` 转为 `/`，折叠 `.` 与多余 `/`，合法折叠中间 `..`，并拒绝空路径、NUL 字节以及越出仓库根的 `..` 路径。
- JSON 输出不依赖外部 JSON 构造库，对双引号、反斜杠、换行、制表及所有 `< 0x20` 控制字符按 RFC 8259 转义，且字段顺序完全确定。
