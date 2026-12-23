# 项目规范模板初始化脚本（PowerShell 7+ / Windows PowerShell 5.1 兼容）。
# 只读模板、写目标项目；不执行 git 写操作、不安装依赖、不发布。
[CmdletBinding()]
param(
    [string]$TargetPath = '',
    [string]$ProjectName = '',
    [string]$ProjectDescription = '',
    [string]$DefaultBranch = 'main',
    [string[]]$ProtectedBranches = @(),
    [string]$IntegrationBranch = '',
    [string]$CompareBaseline = '',
    [string]$VerifyCommand = '',
    [string]$VerifyBudgetSeconds = '180',
    [string]$DocsRoot = 'docs',
    [string]$MigrationsDir = '',
    [string]$MigrationChecksumTable = 'schema_migrations',
    [string]$MigrationRunner = '',
    [string]$DbPreviewCommand = '',
    [switch]$Force,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
$MarkerText = 'managed-by: project-standards-template'
$MdMarker = '<!-- ' + $MarkerText + ' -->'
$HashMarker = '# ' + $MarkerText
$script:isWin = ($env:OS -eq 'Windows_NT')

function Stop-Fatal {
    param([string]$Message)
    [Console]::Error.WriteLine('错误: ' + $Message)
    exit 1
}

function Show-Usage {
    @'
用法: pwsh -NoProfile -File scripts/init.ps1 -TargetPath <目录> -ProjectName <名称> [选项]

必填:
  -TargetPath <目录>             目标项目目录（不存在时创建；不能是模板仓库自身或其子目录）
  -ProjectName <名称>            项目名称（写入 AGENTS.md、README.md、配置）

可选:
  -ProjectDescription <文本>     项目描述（默认: <项目名称> 项目）
  -DefaultBranch <分支>          默认分支（默认: main）
  -ProtectedBranches <列表>      保护分支，逗号分隔或字符串数组，可含 * 模式（默认: 仅默认分支）
  -IntegrationBranch <分支>      集成分支；未提供时生成文档自动移除集成分支相关段落
  -CompareBaseline <引用>        对比基线（默认: origin/<默认分支>）
  -VerifyCommand <命令>          项目验证命令，只记录不执行（默认: 未声明提示）
  -VerifyBudgetSeconds <秒>      整轮验证预算，整数 1..86400（默认: 180）
  -DocsRoot <目录名>             规范目录名，单个路径段（默认: docs）
  -MigrationsDir <相对路径>      启用迁移模块并记录迁移目录；未提供则跳过迁移规范与相关段落
  -MigrationChecksumTable <表>   迁移校验表名（启用时默认: schema_migrations）
  -MigrationRunner <命令>        迁移执行命令（启用时默认: 占位提示）
  -DbPreviewCommand <命令>       隔离库预演命令（启用时默认: 占位提示）
  -Force                         仅覆盖带模板管理标记的文件；无标记文件永不覆盖
  -Help                          显示帮助

退出码: 0 成功（含全部未变更）; 1 参数/校验/写入失败; 2 存在冲突未覆盖（其余文件已处理）
'@ | Write-Host
}

if ($Help) { Show-Usage; exit 0 }

function Assert-PlainValue {
    param([string]$Name, [string]$Value, [int]$Max = 2000)
    if ($null -eq $Value) { $Value = '' }
    if ($Value -match '[\x00-\x1F\x7F]') { Stop-Fatal ('参数 ' + $Name + ' 含换行或控制字符') }
    if ($Value.Contains('{{') -or $Value.Contains('}}')) { Stop-Fatal ('参数 ' + $Name + ' 不得包含模板定界符') }
    if ($Value.Length -gt $Max) { Stop-Fatal ('参数 ' + $Name + ' 过长（上限 ' + $Max + ' 字符）') }
}

function Test-BranchName {
    param([string]$Value, [bool]$AllowWildcard = $false)
    if ($Value.Length -gt 200) { return $false }
    if ($AllowWildcard) {
        if ($Value -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._/*_-]*$') { return $false }
    }
    else {
        if ($Value -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._/_-]*$') { return $false }
    }
    if ($Value -match '\.\.|//|/\.') { return $false }
    if (-not $AllowWildcard -and $Value -match '[/.]$|\.lock$') { return $false }
    if ($AllowWildcard -and $Value -match '\.lock$') { return $false }
    return $true
}

function Test-SensitiveValue {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $false }
    if ($Value -match 'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.') { return $true }
    if ($Value -match '[A-Za-z][A-Za-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@') { return $true }
    if ($Value -match '-----BEGIN [A-Z ]*PRIVATE KEY-----') { return $true }
    if ($Value -match '(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,})') { return $true }
    if ($Value -match '\bBearer\s+(?!<|\$\{|\{\{|YOUR_)[A-Za-z0-9._~+/-]{12,}=*') { return $true }
    $assignRe = '(^|[^A-Za-z0-9_])(token|tokens|password|passwords|passwd|pwd|secret|secrets|webhook|webhooks|api[_-]?key|access[_-]?key|credentials?)\s*[:=]\s*["\u0027]?(?!<[^>]*>|\$\{[^}]*\}|\{\{[^}]*\}\}|YOUR_[A-Za-z0-9_]+|example\.invalid)[^\s"\u0027]{4,}'
    if ($Value -match $assignRe) { return $true }
    if ($Value -match '(^|[^0-9A-Fa-f])[0-9A-Fa-f]{32,}([^0-9A-Fa-f]|$)') { return $true }
    foreach ($word in ($Value -split '\s+')) {
        $w = $word.Trim('"', "'")
        if ($w.Length -ge 32 -and $w -match '^[A-Za-z0-9+/=_-]+$' -and $w -match '[A-Z]' -and $w -match '[a-z]' -and $w -match '[0-9]') { return $true }
    }
    return $false
}

function Get-FileText {
    param([string]$Path)
    return ([System.IO.File]::ReadAllText($Path)).Replace("`r", '')
}

function Expand-ConditionBlocks {
    param([string]$Text, [bool]$UseIntegration, [bool]$UseMigrations)
    $t = $Text.Replace("`r", '')
    if (-not $t.EndsWith("`n")) { $t += "`n" }
    $lines = $t.Split("`n")
    $sb = [System.Text.StringBuilder]::new()
    $open = $null
    $active = $true
    for ($i = 0; $i -lt $lines.Length - 1; $i++) {
        $line = $lines[$i]
        if ($line -match '^[ \t]*<!--\s*standards:(if-integration|if-no-integration|if-migrations|if-no-migrations|endif)\s*-->[ \t]*$') {
            $tag = $Matches[1]
            if ($tag -eq 'endif') {
                if ($null -eq $open) { Stop-Fatal '发现没有起始标记的 standards:endif' }
                $open = $null
                $active = $true
                continue
            }
            if ($null -ne $open) { Stop-Fatal ('条件块不支持嵌套: ' + $tag) }
            $open = $tag
            switch ($tag) {
                'if-integration' { $active = $UseIntegration }
                'if-no-integration' { $active = -not $UseIntegration }
                'if-migrations' { $active = $UseMigrations }
                'if-no-migrations' { $active = -not $UseMigrations }
            }
            continue
        }
        if ($line -match 'standards:(if-|endif)') { Stop-Fatal ('无法识别的条件标记: ' + $line) }
        if ($active) {
            [void]$sb.Append($line)
            [void]$sb.Append("`n")
        }
    }
    if ($null -ne $open) { Stop-Fatal ('条件块未闭合: ' + $open) }
    return $sb.ToString()
}

function Expand-Tokens {
    param([string]$Text, [System.Collections.IDictionary]$Map)
    foreach ($key in @($Map.Keys)) {
        $Text = $Text.Replace('{{' + $key + '}}', [string]$Map[$key])
    }
    return $Text
}

function Assert-NoResidualTokens {
    param([string]$Text, [string]$Label)
    $allowed = @('REQUIREMENT_ID', 'BRANCH_NAME', 'TARGET_BRANCH')
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($Text, '\{\{[A-Z][A-Z0-9_]*\}\}')) {
        $name = $m.Value.Substring(2, $m.Value.Length - 4)
        if ($Label -eq ($script:DocsRoot + '/versions/_template.md') -and $allowed -contains $name) { continue }
        if (-not $found.Contains($m.Value)) { $found.Add($m.Value) }
    }
    if ($found.Count -gt 0) {
        Stop-Fatal ('模板渲染后仍有未识别或未替换的占位符: ' + $Label + ' -> ' + ($found -join ', '))
    }
}

# ---- 模板位置与目标路径 ----
$script:TemplateRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd('\', '/')
if ([string]::IsNullOrWhiteSpace($TargetPath)) { Stop-Fatal '必须提供 -TargetPath' }
$targetInput = $TargetPath.Trim()
try { $targetFull = [System.IO.Path]::GetFullPath($targetInput) } catch { Stop-Fatal ('目标路径不合法: ' + $targetInput) }
if ([System.IO.File]::Exists($targetFull)) { Stop-Fatal ('目标路径是文件而不是目录: ' + $targetFull) }
if ([System.IO.Directory]::Exists($targetFull)) { $targetFull = (Resolve-Path -LiteralPath $targetFull).ProviderPath }
$targetFull = $targetFull.TrimEnd('\', '/')
$cmp = [System.StringComparison]::Ordinal
if ($script:isWin) { $cmp = [System.StringComparison]::OrdinalIgnoreCase }
$rootCmp = $script:TemplateRoot.Replace('\', '/')
$targetCmp = $targetFull.Replace('\', '/')
if ($targetCmp.Equals($rootCmp, $cmp) -or $targetCmp.StartsWith($rootCmp + '/', $cmp)) {
    Stop-Fatal ('目标路径不能是模板仓库自身或其子目录: ' + $targetFull)
}
if (-not [System.IO.Directory]::Exists($targetFull)) {
    try { [void][System.IO.Directory]::CreateDirectory($targetFull) } catch { Stop-Fatal ('无法创建目标目录: ' + $targetFull) }
}
$targetFull = (Resolve-Path -LiteralPath $targetFull).ProviderPath.TrimEnd('\', '/')
$script:TargetFull = $targetFull

# ---- 参数规范化与校验 ----
$ProjectName = ([string]$ProjectName).Trim()
$ProjectDescription = ([string]$ProjectDescription).Trim()
$DefaultBranch = $DefaultBranch.Trim()
$IntegrationBranch = $IntegrationBranch.Trim()
$CompareBaseline = $CompareBaseline.Trim()
$VerifyCommand = $VerifyCommand.Trim()
$VerifyBudgetSeconds = ([string]$VerifyBudgetSeconds).Trim()
$DocsRoot = $DocsRoot.Trim()
$MigrationsDir = $MigrationsDir.Trim()
$MigrationChecksumTable = $MigrationChecksumTable.Trim()
$MigrationRunner = $MigrationRunner.Trim()
$DbPreviewCommand = $DbPreviewCommand.Trim()

if ($ProjectName.Length -eq 0) { Stop-Fatal '项目名称不能为空' }
Assert-PlainValue 'project-name' $ProjectName 200
Assert-PlainValue 'project-description' $ProjectDescription 2000
if ($ProjectDescription.Length -eq 0) { $ProjectDescription = $ProjectName + ' 项目' }
if ($VerifyCommand.Length -eq 0) { $VerifyCommand = '未声明（请在 .project-standards.yml 中补充 verify_command）' }
Assert-PlainValue 'verify-command' $VerifyCommand 2000

Assert-PlainValue 'default-branch' $DefaultBranch 200
if (-not (Test-BranchName $DefaultBranch)) { Stop-Fatal ('默认分支名称不合法: ' + $DefaultBranch) }
if ($IntegrationBranch.Length -gt 0) {
    Assert-PlainValue 'integration-branch' $IntegrationBranch 200
    if (-not (Test-BranchName $IntegrationBranch)) { Stop-Fatal ('集成分支名称不合法: ' + $IntegrationBranch) }
}
if ($CompareBaseline.Length -eq 0) { $CompareBaseline = 'origin/' + $DefaultBranch }
Assert-PlainValue 'compare-baseline' $CompareBaseline 200
if (-not (Test-BranchName $CompareBaseline)) { Stop-Fatal ('对比基线引用不合法（仅允许分支/远程引用形式）: ' + $CompareBaseline) }

$budget = 0
if ($VerifyBudgetSeconds -notmatch '^[0-9]+$' -or -not [int]::TryParse($VerifyBudgetSeconds, [ref]$budget) -or $budget -lt 1 -or $budget -gt 86400) {
    Stop-Fatal '验证预算必须是 1..86400 的整数秒'
}
$VerifyBudgetSeconds = [string]$budget

if ($DocsRoot -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$' -or $DocsRoot.Length -gt 64) {
    Stop-Fatal '规范目录名只能是单个路径段（字母数字开头，可含 . _ -，最长 64）'
}

$protected = @()
foreach ($entry in @($ProtectedBranches)) {
    if ($null -eq $entry) { continue }
    foreach ($part in ([string]$entry -split ',')) {
        $item = $part.Trim()
        if ($item.Length -eq 0) { continue }
        Assert-PlainValue 'protected-branches' $item 200
        if (-not (Test-BranchName -Value $item -AllowWildcard $true)) { Stop-Fatal ('保护分支模式不合法: ' + $item) }
        if ($protected -notcontains $item) { $protected += $item }
    }
}
if ($protected.Count -eq 0) { $protected = @($DefaultBranch) }
$ProtectedDisplay = $protected -join ', '
$ProtectedYaml = (($protected | ForEach-Object { '"' + $_.Replace('\', '\\').Replace('"', '\"') + '"' }) -join ', ')

$useMigrations = ($MigrationsDir.Length -gt 0)
if ($useMigrations) {
    $MigrationsDir = $MigrationsDir.TrimEnd('/')
    if ($MigrationsDir.Length -gt 200 -or $MigrationsDir -notmatch '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$') {
        Stop-Fatal '迁移目录必须是相对路径（正斜杠分隔，不允许 .. 或绝对路径）'
    }
    foreach ($seg in $MigrationsDir.Split('/')) {
        if ($seg -eq '.' -or $seg -eq '..' -or $seg.Length -eq 0) { Stop-Fatal '迁移目录包含非法路径段' }
    }
    Assert-PlainValue 'migration-checksum-table' $MigrationChecksumTable 128
    if ($MigrationChecksumTable -notmatch '^[A-Za-z_][A-Za-z0-9_.]*$') { Stop-Fatal '迁移校验表名不合法' }
    if ($MigrationRunner.Length -eq 0) { $MigrationRunner = '项目迁移命令（由目标项目配置声明）' }
    if ($DbPreviewCommand.Length -eq 0) { $DbPreviewCommand = '项目隔离库预演命令（由目标项目配置声明）' }
    Assert-PlainValue 'migration-runner' $MigrationRunner 1000
    Assert-PlainValue 'db-preview-command' $DbPreviewCommand 1000
}
else {
    $MigrationChecksumTable = ''
    $MigrationRunner = ''
    $DbPreviewCommand = ''
}
$useIntegration = ($IntegrationBranch.Length -gt 0)

# ---- 敏感参数拒绝（只报参数名，不回显取值）----
$namedValues = [ordered]@{
    'project-name' = $ProjectName
    'project-description' = $ProjectDescription
    'default-branch' = $DefaultBranch
    'protected-branches' = $ProtectedDisplay
    'integration-branch' = $IntegrationBranch
    'compare-baseline' = $CompareBaseline
    'verify-command' = $VerifyCommand
    'verify-budget-seconds' = $VerifyBudgetSeconds
    'docs-root' = $DocsRoot
    'migrations-dir' = $MigrationsDir
    'migration-checksum-table' = $MigrationChecksumTable
    'migration-runner' = $MigrationRunner
    'db-preview-command' = $DbPreviewCommand
}
$sensitiveNames = @()
foreach ($key in $namedValues.Keys) {
    if (Test-SensitiveValue -Value ([string]$namedValues[$key])) { $sensitiveNames += $key }
}
if ($sensitiveNames.Count -gt 0) {
    Stop-Fatal ('以下参数疑似包含凭据或敏感值，已拒绝写入（不回显具体值）: ' + ($sensitiveNames -join ', '))
}

# ---- 渲染 ----
$TokenMap = [ordered]@{
    'PROJECT_NAME' = $ProjectName
    'PROJECT_DESCRIPTION' = $ProjectDescription
    'DEFAULT_BRANCH' = $DefaultBranch
    'PROTECTED_BRANCHES' = $ProtectedDisplay
    'PROTECTED_BRANCHES_YAML' = $ProtectedYaml
    'INTEGRATION_BRANCH' = $IntegrationBranch
    'COMPARE_BASELINE' = $CompareBaseline
    'VERIFY_COMMAND' = $VerifyCommand
    'VERIFY_BUDGET_SECONDS' = $VerifyBudgetSeconds
    'DOCS_ROOT' = $DocsRoot
}
if ($useMigrations) {
    $TokenMap['MIGRATIONS_DIR'] = $MigrationsDir
    $TokenMap['MIGRATION_CHECKSUM_TABLE'] = $MigrationChecksumTable
    $TokenMap['MIGRATION_RUNNER'] = $MigrationRunner
    $TokenMap['DB_PREVIEW_COMMAND'] = $DbPreviewCommand
}
$script:TokenMap = $TokenMap
$script:DocsRoot = $DocsRoot
$script:Files = [System.Collections.Generic.List[object]]::new()

function Add-RenderedMarkdown {
    param([string]$Src, [string]$Dest, [bool]$AppendMarker = $false)
    $srcPath = Join-Path $script:TemplateRoot ($Src.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    if (-not [System.IO.File]::Exists($srcPath)) { Stop-Fatal ('缺少模板源文件: ' + $Src) }
    $raw = Get-FileText $srcPath
    $out = Expand-ConditionBlocks -Text $raw -UseIntegration $useIntegration -UseMigrations $useMigrations
    $out = Expand-Tokens -Text $out -Map $script:TokenMap
    Assert-NoResidualTokens -Text $out -Label $Dest
    $marker = '<!-- ' + $MarkerText + ' -->'
    if ($AppendMarker) {
        if (-not $out.EndsWith("`n")) { $out += "`n" }
        $out += $marker + "`n"
    }
    else {
        $out = $marker + "`n" + $out
    }
    $script:Files.Add([pscustomobject]@{ Rel = $Dest; Content = $out; Exec = $false })
}

function Add-HashFile {
    param([string]$Src, [string]$Dest)
    $srcPath = Join-Path $script:TemplateRoot ($Src.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    if (-not [System.IO.File]::Exists($srcPath)) { Stop-Fatal ('缺少模板源文件: ' + $Src) }
    $raw = Get-FileText $srcPath
    Assert-NoResidualTokens -Text $raw -Label $Dest
    $out = '# ' + $MarkerText + "`n" + $raw
    $script:Files.Add([pscustomobject]@{ Rel = $Dest; Content = $out; Exec = $false })
}

function Add-GitContext {
    param([string]$Src, [string]$Dest)
    $srcPath = Join-Path $script:TemplateRoot ($Src.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    if (-not [System.IO.File]::Exists($srcPath)) { Stop-Fatal ('缺少模板源文件: ' + $Src) }
    $raw = Get-FileText $srcPath
    Assert-NoResidualTokens -Text $raw -Label $Dest
    $nl = $raw.IndexOf("`n")
    if ($raw.StartsWith('#!') -and $nl -ge 0) {
        $first = $raw.Substring(0, $nl)
        $rest = $raw.Substring($nl + 1)
        $out = $first + "`n" + '# ' + $MarkerText + "`n" + $rest
    }
    else {
        $out = '# ' + $MarkerText + "`n" + $raw
    }
    $script:Files.Add([pscustomobject]@{ Rel = $Dest; Content = $out; Exec = $true })
}

function Add-ProjectConfig {
    $Src = 'templates/project-config.example.yml'
    $Dest = '.project-standards.yml'
    $srcPath = Join-Path $script:TemplateRoot ($Src.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    if (-not [System.IO.File]::Exists($srcPath)) { Stop-Fatal ('缺少模板源文件: ' + $Src) }
    $raw = Get-FileText $srcPath
    $sb = [System.Text.StringBuilder]::new()
    foreach ($line in $raw.Split("`n")) {
        $trimmed = $line.Trim()
        if ($trimmed.Length -eq 0) { continue }
        if ($trimmed.StartsWith('#')) { continue }
        if (-not $useMigrations -and $trimmed -match '^(migrations_dir|migration_checksum_table|migration_runner|db_preview_command):') { continue }
        [void]$sb.Append($line)
        [void]$sb.Append("`n")
    }
    $out = Expand-Tokens -Text $sb.ToString() -Map $script:TokenMap
    Assert-NoResidualTokens -Text $out -Label $Dest
    $header = '# ' + $MarkerText + "`n" + '# 项目规范配置：仅非敏感元数据与命令；验证命令只记录，不在初始化阶段执行。' + "`n"
    $out = $header + $out
    $script:Files.Add([pscustomobject]@{ Rel = $Dest; Content = $out; Exec = $false })
}

Add-RenderedMarkdown 'templates/AGENTS.md' 'AGENTS.md'
Add-RenderedMarkdown 'CLAUDE.md' 'CLAUDE.md'
Add-RenderedMarkdown 'GEMINI.md' 'GEMINI.md'
Add-RenderedMarkdown 'CODEX.md' 'CODEX.md'
Add-RenderedMarkdown 'OPENCODE.md' 'OPENCODE.md'
Add-RenderedMarkdown 'templates/CONTRIBUTING.md' 'CONTRIBUTING.md'
Add-RenderedMarkdown 'templates/README.md' 'README.md'
Add-ProjectConfig
Add-HashFile '.editorconfig' '.editorconfig'
Add-HashFile '.gitattributes' '.gitattributes'
Add-HashFile '.gitignore' '.gitignore'

Add-RenderedMarkdown 'docs/standards/README.md' ($DocsRoot + '/standards/README.md')
Add-RenderedMarkdown 'docs/standards/workspace.md' ($DocsRoot + '/standards/workspace.md')
Add-RenderedMarkdown 'docs/standards/git-workflow.md' ($DocsRoot + '/standards/git-workflow.md')
Add-RenderedMarkdown 'docs/standards/verification.md' ($DocsRoot + '/standards/verification.md')
Add-RenderedMarkdown 'docs/standards/configuration-release.md' ($DocsRoot + '/standards/configuration-release.md')
Add-RenderedMarkdown 'docs/standards/external-integrations.md' ($DocsRoot + '/standards/external-integrations.md')
if ($useMigrations) {
    Add-RenderedMarkdown 'docs/standards/migration-immutability.md' ($DocsRoot + '/standards/migration-immutability.md')
}
Add-RenderedMarkdown 'docs/versions/README.md' ($DocsRoot + '/versions/README.md')
Add-RenderedMarkdown 'docs/versions/_template.md' ($DocsRoot + '/versions/_template.md')

Add-RenderedMarkdown '.agents/skills/git-commit/SKILL.md' '.agents/skills/git-commit/SKILL.md' $true
Add-RenderedMarkdown '.agents/skills/git-commit/references/branch-and-docs-rules.md' '.agents/skills/git-commit/references/branch-and-docs-rules.md'
Add-RenderedMarkdown '.agents/skills/git-commit/references/commit-message-template.md' '.agents/skills/git-commit/references/commit-message-template.md'
Add-RenderedMarkdown '.agents/skills/git-commit/references/project-detection.md' '.agents/skills/git-commit/references/project-detection.md'
Add-GitContext '.agents/skills/git-commit/scripts/git-context' '.agents/skills/git-commit/scripts/git-context'

# ---- 预检：创建 / 更新 / 未变更 / 冲突 ----
$create = [System.Collections.Generic.List[object]]::new()
$overwrite = [System.Collections.Generic.List[object]]::new()
$unchanged = [System.Collections.Generic.List[object]]::new()
$conflicts = [System.Collections.Generic.List[object]]::new()
foreach ($f in $script:Files) {
    $abs = Join-Path $script:TargetFull ($f.Rel.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    if ([System.IO.File]::Exists($abs)) {
        $existing = Get-FileText $abs
        if ($existing -ceq $f.Content) {
            $unchanged.Add($f)
        }
        elseif ($existing.Contains($MarkerText)) {
            if ($Force) { $overwrite.Add($f) }
            else { $conflicts.Add([pscustomobject]@{ Rel = $f.Rel; Reason = '模板托管文件已变更，需 -Force 才会更新' }) }
        }
        else {
            $conflicts.Add([pscustomobject]@{ Rel = $f.Rel; Reason = '已存在且不含模板管理标记，永不覆盖' })
        }
    }
    elseif ([System.IO.Directory]::Exists($abs)) {
        $conflicts.Add([pscustomobject]@{ Rel = $f.Rel; Reason = '目标路径已存在且不是普通文件' })
    }
    else {
        $create.Add($f)
    }
}

Write-Host ('模板仓库: ' + $script:TemplateRoot)
Write-Host ('目标项目: ' + $script:TargetFull)
if ($useIntegration) { Write-Host ('集成分支: ' + $IntegrationBranch) } else { Write-Host '集成分支: 未启用（已移除相关段落）' }
if ($useMigrations) { Write-Host ('迁移模块: 已启用（' + $MigrationsDir + '）') } else { Write-Host '迁移模块: 未启用（跳过迁移规范）' }
Write-Host ''

if ($conflicts.Count -gt 0) {
    Write-Host ('冲突（共 ' + $conflicts.Count + ' 个，不会覆盖）:')
    foreach ($c in $conflicts) { Write-Host ('  CONFLICT ' + $c.Rel + ' — ' + $c.Reason) }
}
if ($create.Count -gt 0) {
    Write-Host ('创建（' + $create.Count + '）:')
    foreach ($f in $create) { Write-Host ('  CREATE ' + $f.Rel) }
}
if ($overwrite.Count -gt 0) {
    Write-Host ('更新（-Force，仅带模板管理标记的文件，共 ' + $overwrite.Count + '）:')
    foreach ($f in $overwrite) { Write-Host ('  OVERWRITE ' + $f.Rel) }
}
if ($unchanged.Count -gt 0) {
    Write-Host ('未变更（跳过，共 ' + $unchanged.Count + '）:')
    foreach ($f in $unchanged) { Write-Host ('  UNCHANGED ' + $f.Rel) }
}
Write-Host ''

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$writeList = @()
foreach ($f in $create) { $writeList += $f }
foreach ($f in $overwrite) { $writeList += $f }
foreach ($f in $writeList) {
    $abs = Join-Path $script:TargetFull ($f.Rel.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
    try {
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($abs))
        [System.IO.File]::WriteAllText($abs, $f.Content, $utf8NoBom)
    }
    catch {
        Stop-Fatal ('写入失败: ' + $abs + ' -> ' + $_.Exception.Message)
    }
    if ($f.Exec -and -not $script:isWin) {
        try { & chmod +x $abs | Out-Null } catch { }
    }
}

Write-Host '下一步（本脚本未执行，请确认授权后手动运行）:'
Write-Host ('  git -C "' + $script:TargetFull + '" diff --check')
Write-Host ('  pwsh -NoProfile -File "' + (Join-Path $script:TemplateRoot 'scripts/verify-template.ps1') + '" -TargetPath "' + $script:TargetFull + '"')
Write-Host ('  bash "' + (Join-Path $script:TemplateRoot 'scripts/verify-template.sh') + '" --target "' + $script:TargetFull + '"')

if ($conflicts.Count -gt 0) {
    Write-Host ''
    Write-Host ('初始化完成但存在 ' + $conflicts.Count + ' 个冲突未覆盖；解决冲突后可重复运行本脚本（幂等）。')
    exit 2
}
Write-Host ''
Write-Host '初始化完成。'
exit 0
