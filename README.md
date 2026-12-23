# project-standards-template

仓库地址：https://github.com/Mr-cjf/project-standards-template

通用项目规范模板仓库：把 Agent 协作入口、工程规范、版本与需求文档制度、Git 提交技能和初始化脚本维护在一处，用一次性初始化把同一套标准落到任意新项目或既有项目。仓库本身不绑定具体语言、框架、数据库、云平台或业务领域。

适合想为单个项目或团队多个项目统一 Agent 协作入口、Git 提交规范、需求与分支制度的人使用，新项目与既有项目均可接入。

## 仓库包含什么

- **根入口**：`AGENTS.md` 是任务分诊与协作流程入口；`CLAUDE.md`、`GEMINI.md`、`CODEX.md`、`OPENCODE.md` 是各工具的轻量入口，只引用 `AGENTS.md`。
- **主题规范**：`docs/standards/` 下按主题维护正文，[规范索引](docs/standards/README.md) 提供查阅顺序。
- **版本与需求**：`docs/versions/` 定义需求标识、功能分支与需求文档的绑定关系及模板。
- **提交技能**：`.agents/skills/git-commit/` 提供提交前的只读采集、分支与文档规则、提交信息模板和验证边界。
- **初始化模板**：`templates/` 是写入目标项目的入口文件与配置清单，源内容与根入口、主题规范保持一致。
- **初始化与校验脚本**：`scripts/init.ps1`（PowerShell 7+ 与 Windows PowerShell 5.1 兼容）与 `scripts/init.sh`（POSIX 环境需 bash）负责渲染；`scripts/verify-template.ps1` 与 `scripts/verify-template.sh` 负责只读自检。
- **编辑器与忽略约定**：`.editorconfig`、`.gitattributes`、`.gitignore`。

## 获取仓库

```bash
git clone https://github.com/Mr-cjf/project-standards-template.git
```

以下命令均在克隆后的模板仓库根目录执行。

## 运行环境

- **PowerShell**：`scripts/init.ps1` 与 `scripts/verify-template.ps1` 兼容 Windows PowerShell 5.1 及以上与 PowerShell 7+。
- **bash**：`scripts/init.sh`、`scripts/verify-template.sh` 以及提交技能中的 `scripts/git-context` 需要 bash；Windows 上可使用 Git Bash。
- **自检的可选依赖**：`verify-template` 使用的 `git`、`bash`、`pwsh`/`powershell` 缺失时，对应检查降级为 WARN 并计入「本次未覆盖」清单，不判失败；需要完整覆盖时先安装并加入 PATH 后重跑。

## 快速开始

先确认目标目录不是本仓库自身或它的子目录。初始化脚本只读写目标路径，不执行 `git init`、`git add`、`git commit`、`git push`、依赖安装或发布命令。

PowerShell：

```powershell
pwsh -NoProfile -File .\scripts\init.ps1 `
  -TargetPath 'C:\work\my-project' `
  -ProjectName 'my-project' `
  -ProjectDescription '一句话说明项目用途' `
  -DefaultBranch 'main' `
  -ProtectedBranches 'main,release/*' `
  -VerifyCommand 'echo verify'
```

Git Bash 或其它 bash 环境：

```bash
bash scripts/init.sh \
  --target /c/work/my-project \
  --project-name my-project \
  --project-description '一句话说明项目用途' \
  --default-branch main \
  --protected-branches 'main,release/*' \
  --verify-command 'echo verify'
```

启用可选迁移模块与集成分支时追加对应参数，例如 `-MigrationsDir 'db/migrations' -IntegrationBranch 'integration'`（POSIX 版为 `--migrations-dir db/migrations --integration-branch integration`）。

初始化完成后脚本会列出创建、覆盖、跳过与冲突的文件，并打印下一步验证命令，但不会执行验证。校验脚本只维护在模板仓库中，不会被复制到目标项目，请在模板仓库根目录运行：

```powershell
pwsh -NoProfile -File .\scripts\verify-template.ps1 -TargetPath 'C:\work\my-project'
```

```bash
bash scripts/verify-template.sh --target /c/work/my-project
```

若目标项目已经是 Git 仓库，还可以用 `git -C /c/work/my-project diff --check` 检查空白问题；初始化脚本不会执行 `git init`，目标目录尚未初始化 Git 时跳过这条命令即可。

也可以在任意目录用模板仓库的绝对路径调用，与初始化脚本打印的下一步命令一致：

```bash
bash /c/work/project-standards-template/scripts/verify-template.sh --target /c/work/my-project
```

## 初始化后会得到什么

初始化脚本把渲染结果写入目标项目（下表以默认文档目录 `docs` 为例，实际目录由 `-DocsRoot`/`--docs-root` 决定）：

- **根入口与说明**：`AGENTS.md`（任务分诊与协作流程入口）、`CLAUDE.md`、`GEMINI.md`、`CODEX.md`、`OPENCODE.md`、`CONTRIBUTING.md`、`README.md`。
- **项目配置**：`.project-standards.yml`，登记项目元数据与命令；未传验证命令时 `verify_command` 只有未声明提示，需补充项目实际命令。
- **编辑器与忽略约定**：`.editorconfig`、`.gitattributes`、`.gitignore`。
- **主题规范**：`docs/standards/README.md`、`workspace.md`、`git-workflow.md`、`verification.md`、`configuration-release.md`、`external-integrations.md`；提供 `-MigrationsDir`/`--migrations-dir` 时额外生成 `docs/standards/migration-immutability.md`。
- **版本与需求制度**：`docs/versions/README.md` 与 `docs/versions/_template.md`。
- **提交技能**：`.agents/skills/git-commit/` 下的 `SKILL.md`、`references/branch-and-docs-rules.md`、`references/commit-message-template.md`、`references/project-detection.md` 与 `scripts/git-context`。
- **不会生成**：`scripts/` 与 `templates/` 不复制到目标项目；迁移目录和迁移脚本也不创建，只在配置中登记。

## 只借用部分规范或技能

不运行初始化脚本、想手工复制部分内容时，请注意模板源文件本身带有未渲染的占位符与条件块，直接拷贝会残留模板语法：

- 主题规范（`docs/standards/`）与提交技能（`.agents/skills/git-commit/`）中含有 `{{DOCS_ROOT}}`、`{{DEFAULT_BRANCH}}`、`{{PROTECTED_BRANCHES}}`、`{{VERIFY_COMMAND}}` 等占位符，以及 `standards:if-*` / `standards:endif` 条件块标记。手工复制时需按下文[占位符](#占位符)登记表逐项替换为项目实际值，并删除不适用条件块的分支与标记。
- `AGENTS.md` 是任务分诊入口，单独复制会留下指向 `docs/standards/`、`docs/versions/` 与提交技能的死链。
- 更稳妥的做法仍是先用 `init` 脚本渲染到目标项目，再删除不需要的目录或文件。

## 初始化参数

| PowerShell 参数 | POSIX 参数 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `-TargetPath` | `--target` | 必填 | 目标项目目录，不存在时创建；不能是模板仓库自身或子目录 |
| `-ProjectName` | `--project-name` | 必填 | 项目名，渲染到入口文件、README 与配置 |
| `-ProjectDescription` | `--project-description` | `{{PROJECT_NAME}} 项目` | 一句话项目描述 |
| `-DefaultBranch` | `--default-branch` | `main` | 默认分支、功能分支拉出与同步的基线 |
| `-ProtectedBranches` | `--protected-branches` | 与默认分支相同 | 受保护分支名单，逗号分隔；可含通配模式（如 `release/*`） |
| `-IntegrationBranch` | `--integration-branch` | 空（未声明） | 集成分支；未提供时相关条款与段落从生成文档中移除 |
| `-CompareBaseline` | `--compare-baseline` | `origin/` 加默认分支 | PR 前全量差异审查的对比基线 |
| `-VerifyCommand` | `--verify-command` | 未声明提示 | 项目验证命令；只记录到配置，不在初始化时执行 |
| `-VerifyBudgetSeconds` | `--verify-budget-seconds` | `180` | 整轮验证预算，1 到 86400 的整数秒 |
| `-DocsRoot` | `--docs-root` | `docs` | 规范与版本文档在目标项目中的根目录，单个路径段 |
| `-MigrationsDir` | `--migrations-dir` | 空（未启用） | 提供时启用迁移模块并写入迁移目录 |
| `-MigrationChecksumTable` | `--migration-checksum-table` | `schema_migrations` | 迁移校验记录所在表名 |
| `-MigrationRunner` | `--migration-runner` | 待项目声明的占位说明 | 项目迁移命令说明 |
| `-DbPreviewCommand` | `--db-preview-command` | 待项目声明的占位说明 | 隔离库预演命令说明 |
| `-Force` | `--force` | 关闭 | 仅允许覆盖带有模板管理标记的文件 |
| `-Help` | `-h` / `--help` | — | 打印脚本用法 |

PowerShell 还接受 `-ProtectedBranches 'main','release/*'` 形式的数组。POSIX 版支持 `--选项=值` 写法。可选参数（项目描述、验证命令、集成分支、迁移目录等）为空时按未提供处理；必填参数与默认分支/文档目录传空会校验失败。

## 可选模块与条件内容

- **集成分支**：不提供时生成文档走「未声明集成分支」分支，关于集成分支的段落、表格行与检查项不会出现；提供时渲染完整内容。条件内容在模板源中用独立成行的注释标记包裹：`standards:if-integration`、`standards:if-no-integration`、`standards:if-migrations`、`standards:if-no-migrations` 与 `standards:endif`；初始化时按参数保留一支并剥离全部标记，生成结果中不得残留标记。
- **迁移文件不可变**：仅在提供 `MigrationsDir` 时安装 `docs/standards/migration-immutability.md` 并在配置中写入 `migrations_dir`、`migration_checksum_table`、`migration_runner`、`db_preview_command`；未提供时跳过该文档并从索引中移除对应行。迁移目录、校验表和命令只为项目已有迁移机制提供登记位置，模板本身不创建迁移目录或迁移脚本。

## 覆盖策略与管理标记

模板生成的每个文件都带管理标记：Markdown、技能说明与入口文件中的 `managed-by: project-standards-template` 注释，Shell 与配置文件中的 `# managed-by: project-standards-template` 注释行。

- 目标文件不存在：创建。
- 目标文件内容与渲染结果一致：记为未变更，不重写。
- 目标文件内容不同且带管理标记：默认记为冲突并跳过；显式传入 `-Force` 或 `--force` 时才覆盖。
- 目标文件内容不同且不带管理标记：视为用户文件，任何情况下都不覆盖，记入冲突清单，退出码为 2。脚本在写入前一次性报告全部冲突，其它可写文件照常处理。

重复运行同一组参数是幂等的：内容一致的文件保持不变。未带管理标记的用户文件（源码、自定义配置等）任何情况下都不覆盖；带管理标记的文件被改写后默认记为冲突并跳过，显式传入 `-Force` 或 `--force` 时会用模板渲染结果覆盖本地改写。覆盖后建议检查 `git diff` 再决定是否保留本地调整。

## 返回值与校验

- `init` 退出码：`0` 成功且无冲突；`1` 参数非法、存在敏感值或致命错误；`2` 存在未覆盖的冲突文件。
- `verify-template` 退出码：`0` 全部通过；`1` 存在硬失败（缺文件、死链、未登记占位符、语法错误、泄漏命中、目标残留未渲染占位符等）；`2` 参数或环境错误。
- `verify-template` 只读检查：模板仓库结构清单、Markdown 相对链接、占位符登记（`templates/project-config.example.yml` 必须登记全部已注册占位符）、PowerShell 与 bash 语法、工作树与 Git 历史的泄漏扫描；传入目标路径时额外检查生成文件、配置键、链接、占位符残留与泄漏。
- 泄漏扫描区分硬失败（禁用词、JWT、私钥块、已知令牌前缀、Bearer 凭据、带凭据连接地址、常见机器人回调真实地址、内网地址段、长十六进制串、具体凭据赋值）、需人工复核（高熵长串、较长 Base64 样式串）与安全占位符示例（如 `<TOKEN>`、`YOUR_TOKEN`、`${TOKEN}`、`example.invalid`，不计为问题）。
- Git 历史扫描仅在模板仓库自身是 Git 仓库时执行，使用 `git rev-list --all` 遍历提交中的文本文件；未初始化 Git 时给出提示并跳过。可选依赖（`git`、`bash`、`pwsh`/`powershell`）缺失时，对应检查降级为 WARN 并在总结行计入「本次未覆盖」清单，不判为失败；需要完整覆盖时先安装缺失工具并加入 PATH 后重跑。

## 占位符

模板内容只使用下列已注册占位符，由初始化脚本按明确清单逐文件替换；替换后仍出现未识别或不允许残留的占位符时，脚本在写入前失败并列出文件。`scripts/init.sh`、`scripts/init.ps1` 之外的模板源文件不得引入未登记占位符。

| 占位符 | 含义 |
| --- | --- |
| `{{PROJECT_NAME}}` | 项目名 |
| `{{PROJECT_DESCRIPTION}}` | 项目描述 |
| `{{DEFAULT_BRANCH}}` | 默认分支 |
| `{{PROTECTED_BRANCHES}}` | 可读的保护分支名单（逗号分隔） |
| `{{PROTECTED_BRANCHES_YAML}}` | 配置模板中 YAML 列表形式的保护分支（逐项加引号的逗号分隔列表） |
| `{{INTEGRATION_BRANCH}}` | 集成分支；仅在有集成分支时保留的相关段落中出现 |
| `{{COMPARE_BASELINE}}` | PR 全量差异对比基线 |
| `{{VERIFY_COMMAND}}` | 项目验证命令（只记录） |
| `{{VERIFY_BUDGET_SECONDS}}` | 整轮验证预算秒数 |
| `{{DOCS_ROOT}}` | 目标项目中规范与版本文档的根目录 |
| `{{MIGRATIONS_DIR}}` | 数据库迁移目录（仅启用迁移时） |
| `{{MIGRATION_CHECKSUM_TABLE}}` | 迁移校验记录表名（仅启用迁移时） |
| `{{MIGRATION_RUNNER}}` | 项目迁移命令说明（仅启用迁移时） |
| `{{DB_PREVIEW_COMMAND}}` | 隔离库预演命令说明（仅启用迁移时） |

需求文档模板中的需求标识、分支名、目标分支字段延后到创建具体需求时填写，不属于初始化参数；它们只在需求模板中保留为待填占位，校验脚本允许原地保留并禁止出现在其它生成文件中。

## 安全边界

- 初始化参数只接受非敏感的项目元数据与命令。参数值包含 JWT、私钥块、带凭据的连接地址、常见令牌前缀、具体凭据赋值或内网地址段时，脚本在写入前拒绝执行；错误信息只报告参数名，不回显参数值。
- `.project-standards.yml` 只登记非敏感元数据与命令；真实凭据一律通过目标项目自己的受控机制管理，不写入规范、示例或提交。
- 示例中的 `<TOKEN>`、`<PASSWORD>`、`<INTERNAL_URL>`、`YOUR_TOKEN`、`${TOKEN}`、`example.invalid` 只用于说明字段含义，不代表真实配置。
- 初始化脚本只接受目标路径作为写入范围，拒绝把模板仓库自身或其子目录当作目标；除写入目标文件外不执行 Git 写操作、依赖安装、发布或外部调用。

## 维护模板仓库

- 主题规范或协作流程变更时，同步更新根入口、`templates/` 下对应入口与相关引用；正文只维护一份，入口只做分诊与引用。
- 新增占位符必须同时登记到 `templates/project-config.example.yml` 与两个初始化脚本、两个校验脚本，并在本文件说明；否则校验会硬失败。
- 新增或调整泄漏规则、硬失败关键词时，规则来源在 `verify-template.ps1` 与 `verify-template.sh` 中成对维护；校验脚本自身不得包含字面连续关键词。
- 提交前运行 `bash -n scripts/init.sh scripts/verify-template.sh`、PowerShell 语法解析与两个 `verify-template` 脚本；若仓库已纳入 Git，再用 `git diff --check` 检查空白问题。

## 许可证

本仓库采用 [MIT License](./LICENSE) 许可，Copyright (c) 2026 Mr-cjf。
