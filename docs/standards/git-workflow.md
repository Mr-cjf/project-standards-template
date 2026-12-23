# Git 工作流规范

> 提交信息格式、PR 流程、分支合并方向与合并门禁的完整规范。
> 所有会改变 Git 状态或历史的操作（merge / rebase / cherry-pick / 回滚等）执行前必须先按[工作区与信息保护规范](workspace.md)与本文核对授权；除项目规范和用户明确授权外，不得执行。

## 项目配置声明

分支角色、目标分支、保护名单、对比基线、CI 命令和发布命令必须由目标项目配置声明；没有声明时停在预览或要求确认，不得根据分支名称猜测或套用默认值。

| 角色 / 参数 | 占位符 | 约束 |
| --- | --- | --- |
| 默认分支 | `{{DEFAULT_BRANCH}}` | 功能分支的拉出与同步基线 |
<!-- standards:if-integration -->
| 集成分支 | `{{INTEGRATION_BRANCH}}` | 未声明时，本文中与集成分支相关的条款不适用 |
<!-- standards:endif -->
| 保护分支 | `{{PROTECTED_BRANCHES}}` | 命中时停止写操作，除非项目规范和用户授权都明确允许 |
| 对比基线 | `{{COMPARE_BASELINE}}` | PR 前全量差异审查的基线（如默认分支），由项目配置声明 |
| 验证命令 | `{{VERIFY_COMMAND}}` | 只记录在项目配置中，执行时按用户授权 |
| 发布命令与目标分支 | 由项目配置声明 | 未声明时不得合并到发布目标或执行发布 |

## 执行清单

> 强制性规范。缺失任一项视为任务未完成。

- [ ] 提交信息格式：`<type>: <描述>`（feat/fix/refactor/docs/test/chore/ci/perf）
- [ ] PR 前用 `git diff {{COMPARE_BASELINE}}...HEAD` 审查全量差异（不只是最后一次提交）
- [ ] 同一功能的代码变更必须在同一 PR 中（禁止拆分为多个 PR 规避审查）
- [ ] PR 合并前项目配置的 CI 验证通过（`{{VERIFY_COMMAND}}` 不允许跳过）
- [ ] 禁止 force push 到保护分支 `{{PROTECTED_BRANCHES}}`
<!-- standards:if-integration -->
- [ ] 功能分支与集成分支 `{{INTEGRATION_BRANCH}}` 之间只允许 `{{INTEGRATION_BRANCH}} ← 功能分支` 单向合并；禁止把 `{{INTEGRATION_BRANCH}}` 的代码或集成历史引入功能分支（仅当项目声明了集成分支时适用）
<!-- standards:endif -->
- [ ] 功能分支只从默认分支 `{{DEFAULT_BRANCH}}`（或其专用依赖分支的被依赖功能分支）同步
<!-- standards:if-integration -->
- [ ] 合并完成后已切回自己的功能分支；提交 / push 前确认当前分支不是保护分支或集成分支
<!-- standards:endif -->
<!-- standards:if-no-integration -->
- [ ] 合并完成后已切回自己的功能分支；提交 / push 前确认当前分支不是保护分支
<!-- standards:endif -->

---

## 提交信息格式

```
<type>: <简短描述>

<详细说明（可选）>
```

| Type | 用途 | 示例 |
|------|------|------|
| `feat` | 新功能 | `feat: 添加用户批量导入接口` |
| `fix` | Bug 修复 | `fix: 修复并发写入时的数据竞争` |
| `refactor` | 重构（不改变行为） | `refactor: 提取订单校验逻辑到独立服务` |
| `docs` | 文档 | `docs: 补充配置项说明` |
| `test` | 测试 | `test: 补充分页参数边界测试` |
| `chore` | 构建/工具 | `chore: 升级构建工具到最新稳定版` |
| `ci` | CI/CD | `ci: 修复流水线跳过检查的问题` |
| `perf` | 性能优化 | `perf: 为查询补充组合索引` |

---

## PR 流程

1. **创建 PR 前**：
   ```bash
   # 审查自对比基线分叉以来的所有变更
   git diff {{COMPARE_BASELINE}}...HEAD

   # 确认项目配置的验证命令通过
   {{VERIFY_COMMAND}}
   ```

2. **PR 描述**：说明变更原因（Why）而非罗列变更内容（What）

3. **合并前**：
   - [ ] CI 与验证命令全部通过（不允许跳过）
   - [ ] 至少一人 Code Review 通过
   - [ ] 无 unresolved 的 CR 意见
   - [ ] 已检查 CI 状态、Review 结论、未解决冲突和验证结果

---

<!-- standards:if-integration -->
## 分支合并方向

> 核心原则：功能分支与集成分支 `{{INTEGRATION_BRANCH}}` 之间只允许 `{{INTEGRATION_BRANCH}} ← 功能分支` 单向集成（仅当项目声明了集成分支时适用）。禁止把 `{{INTEGRATION_BRANCH}}` 作为来源、功能分支作为目标，反向引入其集成历史或尚未进入该功能分支基线的改动。本约束按分支角色判定，不因分支命名或操作入口（CLI / PR / MR）不同而改变。项目未声明集成分支时，本节中与集成分支相关的条款不适用；合并方向仍以项目配置声明为准。

### 合并方向矩阵

| 来源 → 目标 | 是否允许 | 说明 |
|------------|---------|------|
| 功能分支 → `{{INTEGRATION_BRANCH}}` | ✅ 允许 | 唯一允许的功能分支与集成分支集成方向：通过 PR merge，或经用户授权在集成分支上合并 |
| `{{INTEGRATION_BRANCH}}` → 功能分支 | ❌ 禁止 | 反向引入，含 merge / pull / rebase / cherry-pick / PR 等全部入口 |
| `{{DEFAULT_BRANCH}}` → 功能分支 | ✅ 允许 | 功能分支的默认同步基线 |
| `{{DEFAULT_BRANCH}}` → `{{INTEGRATION_BRANCH}}` | ✅ 允许 | 集成分支同步主线修复，属基线同步，不受单向约束限制 |
| 被依赖功能分支 → 其专用依赖分支 | ✅ 允许 | 仅在存在明确依赖时创建并**持续同步**被依赖功能的提交；不得借该入口引入集成分支内容 |
| 功能分支 → 发布目标 | 按发布流程 | 目标分支与合并方向由项目配置声明；未声明时不得根据分支名称猜测，按发布流程/另行约定执行 |

### 禁止的反向操作（同根因，全部禁止）

在功能分支上执行以下任一操作，都属于「从 `{{INTEGRATION_BRANCH}}` 反向引入」：

- 禁止 `git merge {{INTEGRATION_BRANCH}}` / `git merge origin/{{INTEGRATION_BRANCH}}`
- 禁止 `git pull origin {{INTEGRATION_BRANCH}}`（含 `git pull --rebase origin {{INTEGRATION_BRANCH}}`）
- 禁止 `git rebase origin/{{INTEGRATION_BRANCH}}` / `git rebase --onto origin/{{INTEGRATION_BRANCH}}`
- 禁止创建源为 `{{INTEGRATION_BRANCH}}`、目标为功能分支的 PR / MR
- 禁止从 `{{INTEGRATION_BRANCH}}` 分支引用（`{{INTEGRATION_BRANCH}}`、`origin/{{INTEGRATION_BRANCH}}`，或仅存在于该分支的提交）cherry-pick 到功能分支
- 禁止先把 `{{INTEGRATION_BRANCH}}` 合入功能分支、解决冲突后再提交
- 禁止以 `{{INTEGRATION_BRANCH}}` 为来源检出文件内容（如 `git checkout origin/{{INTEGRATION_BRANCH}} -- <路径>`）
- 禁止 `git reset --hard origin/{{INTEGRATION_BRANCH}}`、`git restore --source=origin/{{INTEGRATION_BRANCH}} <路径>`
- 禁止 `git merge --squash origin/{{INTEGRATION_BRANCH}}`

禁止的原因是「反向引入 `{{INTEGRATION_BRANCH}}` 的代码或集成历史」，不是某条具体命令；任何能达成同样效果的等价操作同样禁止。

### 允许的操作

> 以下仅说明方向是否合规，不构成对 Git 写操作的授权。任何 merge / rebase / cherry-pick / push / reset 等改变 Git 状态或历史的操作，仍须按 `AGENTS.md`「命令与 Git 操作限制」及项目配置声明核对用户明确授权。

- 源为功能分支、目标为 `{{INTEGRATION_BRANCH}}` 的 PR merge（`{{INTEGRATION_BRANCH}} ← 功能分支`）
- 经用户授权，直接在 `{{INTEGRATION_BRANCH}}` 分支上合并功能分支
- 功能分支执行 `git merge origin/{{DEFAULT_BRANCH}}` / `git rebase origin/{{DEFAULT_BRANCH}}`（同步自身基线）

### 不构成违规的情形（避免误判）

- 已包含在功能分支合法基线（`{{DEFAULT_BRANCH}}`）中的共同历史（例如 `{{INTEGRATION_BRANCH}}` 与功能分支都包含的既有提交）
- 来源为 `{{DEFAULT_BRANCH}}` 或功能分支的 cherry-pick（含该功能分支已合入 `{{INTEGRATION_BRANCH}}`、但改动尚未进入 `{{DEFAULT_BRANCH}}` 的情形——此类属依赖场景，按「基线与依赖处理」执行）
- 在 `{{INTEGRATION_BRANCH}}` 分支侧解决集成冲突

不得仅以「某提交曾出现在 `{{INTEGRATION_BRANCH}}` 上」作为违规判定依据。

### 基线与依赖处理

- 功能分支以 `{{DEFAULT_BRANCH}}` 为基线拉出，默认只与 `{{DEFAULT_BRANCH}}` 同步（`git merge origin/{{DEFAULT_BRANCH}}` / `git rebase origin/{{DEFAULT_BRANCH}}`）；不得临时改用其他分支名称绕过本规则。
- 存在明确依赖时，允许以被依赖的功能分支为基线创建专用依赖分支；该分支只允许从被依赖的功能分支与 `{{DEFAULT_BRANCH}}` 同步。
- 需要 `{{INTEGRATION_BRANCH}}` 分支上其他功能的改动时：
  1. 优先等待该功能经正常流程进入 `{{DEFAULT_BRANCH}}`，再从 `{{DEFAULT_BRANCH}}` 同步；
  2. 确实无法等待时，明确依赖关系，从**被依赖的功能分支**创建专用依赖分支；
  3. 禁止从 `{{INTEGRATION_BRANCH}}` 起分支，或复制 `{{INTEGRATION_BRANCH}}` 的集成结果。
- 仅「另起一个分支」不能解决来源问题——新分支的来源必须是 `{{DEFAULT_BRANCH}}` 或功能分支，不能是 `{{INTEGRATION_BRANCH}}`。
- 冲突处理：功能分支与 `{{DEFAULT_BRANCH}}` 的冲突在功能分支解决；与 `{{INTEGRATION_BRANCH}}` 的集成冲突在 `{{INTEGRATION_BRANCH}}` 侧解决，不把解决结果反向合回功能分支。
- 若冲突解决过程中产生了需要进入功能分支的修复，由该功能分支负责人在功能分支内独立重做，并按正常流程（功能分支 → `{{INTEGRATION_BRANCH}}`）提交；不得从 `{{INTEGRATION_BRANCH}}` 取回该修复。`{{INTEGRATION_BRANCH}}` 侧独有提交（集成冲突解决、集成修复）不构成功能分支的可用来源。

### 落地手段（参考，不构成本规范的强制实现）

- CR 时检查 PR 的源分支与目标分支方向。
- 纯文档无法拦截 `git merge`。如需强制，可在 CI 或 pre-push hook 中检测，但不得仅凭「祖先包含 `{{INTEGRATION_BRANCH}}` 提交」判定违规（合法共同历史会误报）；rebase / squash / cherry-pick 也无法通过 merge 父提交完整识别。hook 可被绕过，不能作为唯一门禁。

---

## 合并后回到功能分支

> 强制。合并完成后，集成分支 `{{INTEGRATION_BRANCH}}` 与保护分支 `{{PROTECTED_BRANCHES}}` 只作为集成或受保护分支存在，不得在其上继续开发。

- 执行任何提交或 push 前先确认当前分支：`git branch --show-current` 必须是功能分支；若当前是保护分支或集成分支，先切回自己的功能分支再改。
- 合并操作（功能分支 → `{{INTEGRATION_BRANCH}}`、`{{INTEGRATION_BRANCH}}` → 发布目标、PR merge、经授权的本地 merge / push）完成后，立即切回自己的功能分支，再进行下一次修改。
- 禁止在保护分支或集成分支的工作树中编辑、提交或 `git push`。这些分支上的内容只能来自功能分支的合并结果。
- 合并后发现需要修复：回到功能分支修改并提交，再重新走一次合并；不得在保护分支或集成分支上直接补提交。
- 多个任务或多会话并行时，各自使用独立工作树和独立功能分支，禁止共用保护分支或集成分支工作树。

---
<!-- standards:endif -->
<!-- standards:if-no-integration -->
## 分支合并方向

> 核心原则：功能分支只与默认分支 `{{DEFAULT_BRANCH}}` 及其专用依赖分支同步；合并方向以项目配置声明为准，不根据分支名称猜测。

### 合并方向矩阵

| 来源 → 目标 | 是否允许 | 说明 |
|------------|---------|------|
| `{{DEFAULT_BRANCH}}` → 功能分支 | ✅ 允许 | 功能分支的默认同步基线 |
| 被依赖功能分支 → 其专用依赖分支 | ✅ 允许 | 仅在存在明确依赖时创建并**持续同步**被依赖功能的提交 |
| 功能分支 → 发布目标 | 按发布流程 | 目标分支与合并方向由项目配置声明；未声明时不得根据分支名称猜测，按发布流程/另行约定执行 |

### 基线与依赖处理

- 功能分支以 `{{DEFAULT_BRANCH}}` 为基线拉出，默认只与 `{{DEFAULT_BRANCH}}` 同步（`git merge origin/{{DEFAULT_BRANCH}}` / `git rebase origin/{{DEFAULT_BRANCH}}`）；不得临时改用其他分支名称绕过本规则。
- 存在明确依赖时，允许以被依赖的功能分支为基线创建专用依赖分支；该分支只允许从被依赖的功能分支与 `{{DEFAULT_BRANCH}}` 同步。
- 需要其他功能的改动时，等待该功能经正常流程进入 `{{DEFAULT_BRANCH}}` 后再同步；确实无法等待时，按上一项建立专用依赖分支，不直接引用其他功能分支的未合入改动。
- 仅「另起一个分支」不能解决来源问题——新分支的来源必须是 `{{DEFAULT_BRANCH}}` 或功能分支。
- 冲突处理：功能分支与 `{{DEFAULT_BRANCH}}` 的冲突在功能分支解决。若冲突解决过程中产生了需要进入功能分支的修复，在功能分支内独立重做并提交；修复来源分支的独有提交不构成功能分支的可用来源。

---

## 合并后回到功能分支

> 强制。合并完成后，保护分支 `{{PROTECTED_BRANCHES}}` 只作为受保护分支存在，不得在其上继续开发。

- 执行任何提交或 push 前先确认当前分支：`git branch --show-current` 必须是功能分支；若当前是保护分支，先切回自己的功能分支再改。
- 合并操作（功能分支合并、PR merge、经授权的本地 merge / push）完成后，立即切回自己的功能分支，再进行下一次修改。
- 禁止在保护分支的工作树中编辑、提交或 `git push`。这些分支上的内容只能来自功能分支的合并结果。
- 合并后发现需要修复：回到功能分支修改并提交，再重新走一次合并；不得在保护分支上直接补提交。
- 多个任务或多会话并行时，各自使用独立工作树和独立功能分支，禁止共用保护分支工作树。

---
<!-- standards:endif -->

## 禁止操作

- ❌ force push 到保护分支（如 `git push --force origin {{DEFAULT_BRANCH}}`）
- ❌ `git commit --no-verify`（禁止跳过 pre-commit hooks）
- ❌ 将一个大功能拆成多个小 PR 绕过审查
- ❌ 在 PR 中包含无关的格式化/重构变更
<!-- standards:if-integration -->
- ❌ 在功能分支上以任何形式引入 `{{INTEGRATION_BRANCH}}` 的改动或集成历史（详见「分支合并方向 → 禁止的反向操作」）
<!-- standards:endif -->

---

## CR 检查清单

- [ ] 提交信息是否符合 `<type>: <描述>` 格式？
- [ ] PR 是否包含完整的功能变更（非碎片化）？
- [ ] 是否查看了 `git diff {{COMPARE_BASELINE}}...HEAD` 全量差异？
- [ ] CI 与验证命令是否全部通过？
<!-- standards:if-integration -->
- [ ] PR 的源分支与目标分支方向是否合法（功能分支与集成分支之间只允许 `{{INTEGRATION_BRANCH}} ← 功能分支`）？
- [ ] 功能分支中是否混入了来自 `{{INTEGRATION_BRANCH}}` 的提交或文件内容？
<!-- standards:endif -->
