#requires -Version 5.1
<#
.SYNOPSIS
校验 project-standards-template 模板仓库，并可选校验一个由 init 生成的目标项目。
.DESCRIPTION
只读检查：结构清单、Markdown 相对链接、占位符登记、脚本语法、泄漏扫描（工作树与 Git 历史）
以及可选目标项目的生成结果。不执行任何 Git 写操作、依赖安装或发布命令。
#>
[CmdletBinding()]
param(
    [string]$TemplateRoot = '',
    [string]$TargetPath = '',
    [switch]$Help
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

if ($Help) {
    Write-Host '用法:'
    Write-Host '  pwsh -NoProfile -File scripts/verify-template.ps1 [-TemplateRoot <模板仓库>] [-TargetPath <目标项目>]'
    Write-Host '  bash scripts/verify-template.sh [--template-root <模板仓库>] [--target <目标项目>]'
    Write-Host ''
    Write-Host '退出码: 0 全部通过；1 存在硬失败；2 参数或环境错误。'
    exit 0
}

$script:FailCount = 0
$script:WarnCount = 0
$script:Uncovered = ''
$script:MarkerText = 'managed-by: project-standards-template'

function Write-Pass([string]$msg) { Write-Host ('PASS  ' + $msg) }
function Write-Info([string]$msg) { Write-Host ('INFO  ' + $msg) }
function Add-Fail([string]$msg) { $script:FailCount++; Write-Host ('FAIL  ' + $msg) }
function Add-Warn([string]$msg) { $script:WarnCount++; Write-Host ('WARN  ' + $msg) }
function Add-Uncovered([string]$name) {
    if ($script:Uncovered.Length -gt 0) { $script:Uncovered += ' / ' }
    $script:Uncovered += $name
}

function Get-NormPath([string]$p) {
    $f = [IO.Path]::GetFullPath($p)
    if ($f.Length -gt 3) { $f = $f.TrimEnd('\', '/') }
    return $f
}

function Test-IsUnder([string]$child, [string]$parent) {
    $c = Get-NormPath $child
    $p = Get-NormPath $parent
    if ($c.Equals($p, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $sep = [IO.Path]::DirectorySeparatorChar
    return $c.StartsWith($p + $sep, [StringComparison]::OrdinalIgnoreCase)
}

function Read-TextFile([string]$path) {
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}

function Test-BinaryFile([string]$path) {
    $fs = [IO.File]::OpenRead($path)
    try {
        $buf = New-Object byte[] 4096
        $n = $fs.Read($buf, 0, 4096)
        for ($i = 0; $i -lt $n; $i++) { if ($buf[$i] -eq 0) { return $true } }
        return $false
    } finally { $fs.Dispose() }
}

# ---------- 解析模板根 ----------
if ([string]::IsNullOrWhiteSpace($TemplateRoot)) {
    $TemplateRoot = Join-Path $PSScriptRoot '..'
}
try { $script:Root = Get-NormPath $TemplateRoot } catch {
    Write-Host ('FAIL  无法解析模板仓库路径: ' + $TemplateRoot)
    exit 2
}
if (-not (Test-Path -LiteralPath $script:Root -PathType Container)) {
    Write-Host ('FAIL  模板仓库目录不存在: ' + $script:Root)
    exit 2
}

function Get-RelPath([string]$full) {
    $r = $full.Substring($script:Root.Length)
    $r = $r -replace '^[\\/]+', ''
    return ($r -replace '\\', '/')
}

# ---------- 常量清单 ----------
$script:Registered = @(
    'PROJECT_NAME', 'PROJECT_DESCRIPTION', 'DEFAULT_BRANCH', 'PROTECTED_BRANCHES',
    'PROTECTED_BRANCHES_YAML', 'INTEGRATION_BRANCH', 'COMPARE_BASELINE', 'VERIFY_COMMAND',
    'VERIFY_BUDGET_SECONDS', 'DOCS_ROOT', 'MIGRATIONS_DIR', 'MIGRATION_CHECKSUM_TABLE',
    'MIGRATION_RUNNER', 'DB_PREVIEW_COMMAND'
)
$script:Deferred = @('REQUIREMENT_ID', 'BRANCH_NAME', 'TARGET_BRANCH')

$script:RequiredFiles = @(
    'AGENTS.md', 'CLAUDE.md', 'GEMINI.md', 'CODEX.md', 'OPENCODE.md', 'README.md',
    '.editorconfig', '.gitattributes', '.gitignore',
    'templates/AGENTS.md', 'templates/CONTRIBUTING.md', 'templates/README.md', 'templates/project-config.example.yml',
    'docs/standards/README.md', 'docs/standards/workspace.md', 'docs/standards/git-workflow.md',
    'docs/standards/verification.md', 'docs/standards/configuration-release.md',
    'docs/standards/external-integrations.md', 'docs/standards/migration-immutability.md',
    'docs/versions/README.md', 'docs/versions/_template.md',
    '.agents/skills/git-commit/SKILL.md',
    '.agents/skills/git-commit/references/branch-and-docs-rules.md',
    '.agents/skills/git-commit/references/commit-message-template.md',
    '.agents/skills/git-commit/references/project-detection.md',
    '.agents/skills/git-commit/scripts/git-context',
    'scripts/init.ps1', 'scripts/init.sh', 'scripts/verify-template.ps1', 'scripts/verify-template.sh'
)

$script:ManifestDocs = @('README.md', 'workspace.md', 'git-workflow.md', 'verification.md', 'configuration-release.md', 'external-integrations.md')
$script:ManifestSkill = @(
    'SKILL.md', 'references/branch-and-docs-rules.md', 'references/commit-message-template.md',
    'references/project-detection.md', 'scripts/git-context'
)

function Get-TargetManifest([string]$docsRoot, [bool]$migEnabled) {
    $list = New-Object System.Collections.ArrayList
    foreach ($x in @('AGENTS.md', 'CLAUDE.md', 'GEMINI.md', 'CODEX.md', 'OPENCODE.md', 'CONTRIBUTING.md', 'README.md', '.project-standards.yml', '.editorconfig', '.gitattributes', '.gitignore')) { [void]$list.Add($x) }
    foreach ($d in $script:ManifestDocs) { [void]$list.Add("$docsRoot/standards/$d") }
    if ($migEnabled) { [void]$list.Add("$docsRoot/standards/migration-immutability.md") }
    [void]$list.Add("$docsRoot/versions/README.md")
    [void]$list.Add("$docsRoot/versions/_template.md")
    foreach ($s in $script:ManifestSkill) { [void]$list.Add(".agents/skills/git-commit/$s") }
    return @($list)
}

# ---------- Markdown 链接 ----------
function Get-MarkdownLinkTargets([string]$text) {
    $out = New-Object System.Collections.ArrayList
    $inFence = $false
    foreach ($line in ($text -split "`n")) {
        $trim = $line.TrimStart()
        if ($trim.StartsWith('```') -or $trim.StartsWith('~~~')) { $inFence = -not $inFence; continue }
        if ($inFence) { continue }
        $noCode = [regex]::Replace($line, '`[^`]*`', '')
        foreach ($m in [regex]::Matches($noCode, '\]\(\s*(<[^>]+>|[^)\s]+)(?:\s+[^)]*)?\)')) {
            $t = $m.Groups[1].Value.Trim()
            if ($t.StartsWith('<') -and $t.EndsWith('>')) { $t = $t.Substring(1, $t.Length - 2) }
            [void]$out.Add($t)
        }
    }
    return @($out)
}

function Test-MarkdownLinks([string]$fullPath, [string]$displayRel, [bool]$isTemplateRoot) {
    $text = Read-TextFile $fullPath
    $dir = [IO.Path]::GetDirectoryName($fullPath)
    $checked = 0
    foreach ($t in Get-MarkdownLinkTargets $text) {
        if ($t -match '^(?i)(https?:|mailto:|tel:|data:)') { continue }
        if ($t.StartsWith('#')) { continue }
        $path = $t
        $hash = $path.IndexOf('#'); if ($hash -ge 0) { $path = $path.Substring(0, $hash) }
        $q = $path.IndexOf('?'); if ($q -ge 0) { $path = $path.Substring(0, $q) }
        if ($path.Length -eq 0) { continue }
        try { $path = [Uri]::UnescapeDataString($path) } catch { }
        $checked++
        $full = $null
        $sep = [IO.Path]::DirectorySeparatorChar
        if ($isTemplateRoot -and $path.StartsWith('{{DOCS_ROOT}}/')) {
            # 模板中的文档链接以渲染后的项目根为基准：docs/ 对应模板仓库的 docs/。
            $rest = $path.Substring('{{DOCS_ROOT}}/'.Length)
            $full = [IO.Path]::GetFullPath((Join-Path $script:Root (('docs/' + $rest) -replace '/', $sep)))
        } elseif ($isTemplateRoot -and $path -eq '.project-standards.yml') {
            $full = Join-Path $script:Root ('templates' + $sep + 'project-config.example.yml')
        } elseif ($isTemplateRoot -and $path.StartsWith('.agents/')) {
            $full = [IO.Path]::GetFullPath((Join-Path $script:Root ($path -replace '/', $sep)))
        } else {
            $candidate = Join-Path $dir ($path -replace '/', $sep)
            try { $full = [IO.Path]::GetFullPath($candidate) } catch { Add-Fail "链接无法解析: $displayRel -> $t"; continue }
        }
        if ($isTemplateRoot -and $full.StartsWith($script:Root, [StringComparison]::OrdinalIgnoreCase) -eq $false) {
            Add-Fail "链接指向模板仓库之外: $displayRel -> $t"
            continue
        }
        if (-not (Test-Path -LiteralPath $full)) { Add-Fail "链接目标不存在: $displayRel -> $t" }
    }
    return $checked
}

# ---------- 泄漏扫描规则 ----------
# 硬失败关键词在运行时拼接，避免校验脚本自身命中。
$script:HardWords = @(
    [string]::Concat('c', 'n', 'b'),
    [string]::Concat('c', 'n', 'b', '.cool'),
    [string]::Concat('sailor', '-plot-', 'squad'),
    [string]::Concat('sub', '2api'),
    [string]::Concat('aidance', 'vid'),
    [string]::Concat('test', 'hub'),
    [string]::Concat('hub.', 'aidance', 'vid'),
    [string]::Concat('魔力', 'aihub')
)

$script:HardRegexes = @(
    @{ Name = 'JWT 形式令牌'; Pattern = 'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.' },
    @{ Name = '私钥块'; Pattern = ('-----BEGIN ' + '[A-Z ]*PRIVATE KEY-----') },
    @{ Name = '已知令牌前缀'; Pattern = '(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,})' },
    @{ Name = '请求头 Bearer 令牌'; Pattern = '(?i)Authorization\s*:\s*Bearer\s+(?!<|\$\{|\{\{|YOUR_|example\.invalid)[A-Za-z0-9._~+/-]{8,}' },
    @{ Name = '带凭据的连接地址'; Pattern = '[A-Za-z][A-Za-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@' },
    @{ Name = '常见机器人回调真实地址'; Pattern = '(?i)(hooks\.slack\.com/services/|qyapi\.weixin\.qq\.com/cgi-bin/webhook|oapi\.dingtalk\.com/robot/send\?access_token=|open\.feishu\.cn/open-apis/bot/v2/hook/)' },
    @{ Name = '内网地址 10.x'; Pattern = '\b10\.\d{1,3}\.\d{1,3}\.\d{1,3}\b' },
    @{ Name = '内网地址 192.168.x'; Pattern = '\b192\.168\.\d{1,3}\.\d{1,3}\b' },
    @{ Name = '内网地址 172.16-31.x'; Pattern = '\b172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}\b' },
    @{ Name = '长十六进制串'; Pattern = '\b[0-9a-fA-F]{32,}\b' }
)

$script:AssignPattern = '(?i)(^|[^A-Za-z0-9_])(token|tokens|password|passwords|passwd|pwd|secret|secrets|webhook|webhooks|api[_-]?key|access[_-]?key|credentials?)\s*[:=]\s*["\u0027]?([^\s"\u0027]+)'

$script:ReviewRegexes = @(
    @{ Name = '高熵随机长串'; Pattern = '(?<![A-Za-z0-9])(?=[A-Za-z0-9_-]{28,})(?=.*[a-z])(?=.*[A-Z])(?=.*\d)[A-Za-z0-9_-]+' },
    @{ Name = '较长 Base64 样式串'; Pattern = '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{48,}={0,2}(?![A-Za-z0-9+/])' }
)

function Test-SafePlaceholderValue([string]$v) {
    if ($v -match '^(?i)(YOUR_[A-Za-z0-9_]+|<[^>]*>|\$\{[^}]*\}|\{\{[^}]*\}\}|example\.invalid)') { return $true }
    return $false
}

function Get-LineNumber([string]$text, [int]$index) {
    $ln = 1
    for ($i = 0; $i -lt $index -and $i -lt $text.Length; $i++) { if ($text[$i] -eq "`n") { $ln++ } }
    return $ln
}

function Get-LeakReport([string]$text) {
    $hard = New-Object System.Collections.ArrayList
    $review = New-Object System.Collections.ArrayList
    foreach ($w in $script:HardWords) {
        $idx = $text.IndexOf($w, [StringComparison]::OrdinalIgnoreCase)
        if ($idx -ge 0) { [void]$hard.Add(("禁用词命中（第 {0} 行）" -f (Get-LineNumber $text $idx))) }
    }
    foreach ($r in $script:HardRegexes) {
        $m = [regex]::Match($text, $r.Pattern)
        if ($m.Success) { [void]$hard.Add(("{0}（第 {1} 行）" -f $r.Name, (Get-LineNumber $text $m.Index))) }
    }
    foreach ($m in [regex]::Matches($text, $script:AssignPattern)) {
        $val = $m.Groups[3].Value
        if (-not (Test-SafePlaceholderValue $val)) {
            [void]$hard.Add(("疑似凭据赋值 {0}（第 {1} 行）" -f $m.Groups[2].Value, (Get-LineNumber $text $m.Index)))
        }
    }
    $safeCount = ([regex]::Matches($text, '(YOUR_[A-Z][A-Z0-9_]+|<TOKEN>|<PASSWORD>|<INTERNAL_URL>|\$\{TOKEN\}|\{\{TOKEN\}\}|example\.invalid)')).Count
    foreach ($r in $script:ReviewRegexes) {
        $m = [regex]::Match($text, $r.Pattern)
        if ($m.Success) { [void]$review.Add(("{0}（第 {1} 行）" -f $r.Name, (Get-LineNumber $text $m.Index))) }
    }
    return @{ Hard = @($hard); Review = @($review); Safe = $safeCount }
}

function Invoke-LeakScanText([string]$text, [string]$label) {
    $rep = Get-LeakReport $text
    foreach ($h in $rep.Hard) { Add-Fail "泄漏扫描[$label]: $h" }
    foreach ($r in $rep.Review) { Add-Warn "需人工复核[$label]: $r" }
    return $rep
}

# ============================================================
Write-Host '== 1. 模板仓库结构 =='
$script:TemplateFiles = @(Get-ChildItem -LiteralPath $script:Root -Recurse -File -Force | Where-Object {
        $rel = (Get-RelPath $_.FullName)
        -not ($rel -eq '.git' -or $rel.StartsWith('.git/'))
    })
foreach ($rel in $script:RequiredFiles) {
    $full = Join-Path $script:Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Add-Fail "缺少必需文件: $rel"; continue }
    if ((Get-Item -LiteralPath $full).Length -le 0) { Add-Fail "必需文件为空: $rel" }
}
$missing = 0
foreach ($rel in $script:RequiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $script:Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)) -PathType Leaf)) { $missing++ }
}
if ($missing -eq 0) { Write-Pass "结构检查通过：$($script:RequiredFiles.Count) 个必需文件均存在且非空" }

Write-Host '== 2. Markdown 相对链接 =='
$mdCount = 0
foreach ($f in $script:TemplateFiles) {
    if ($f.Extension -ne '.md') { continue }
    $rel = Get-RelPath $f.FullName
    $mdCount++
    [void](Test-MarkdownLinks $f.FullName $rel $true)
}
Write-Host ("INFO  模板仓库检查 Markdown 文件 $mdCount 个")

Write-Host '== 3. 占位符登记 =='
$registeredSet = @{}
foreach ($t in $script:Registered) { $registeredSet[$t] = $true }
$deferredSet = @{}
foreach ($t in $script:Deferred) { $deferredSet[$t] = $true }

$cfgTemplatePath = Join-Path $script:Root 'templates/project-config.example.yml'
if (Test-Path -LiteralPath $cfgTemplatePath -PathType Leaf) {
    $cfgTemplate = Read-TextFile $cfgTemplatePath
    foreach ($t in $script:Registered) {
        if ($cfgTemplate.IndexOf('{{' + $t + '}}', [StringComparison]::Ordinal) -lt 0) {
            Add-Fail "配置清单未登记必需占位符: $t"
        }
    }
}

foreach ($f in $script:TemplateFiles) {
    $rel = Get-RelPath $f.FullName
    if ($rel.StartsWith('scripts/')) { continue }
    if ($f.Length -gt 2097152) { continue }
    if (Test-BinaryFile $f.FullName) { continue }
    $text = Read-TextFile $f.FullName
    $seen = @{}
    foreach ($m in [regex]::Matches($text, '\{\{([A-Z][A-Z0-9_]*)\}\}')) {
        $tok = $m.Groups[1].Value
        if ($seen.ContainsKey($tok)) { continue }
        $seen[$tok] = $true
        if ($registeredSet.ContainsKey($tok)) { continue }
        if ($deferredSet.ContainsKey($tok) -and $rel -eq 'docs/versions/_template.md') { continue }
        Add-Fail "未登记或不允许出现的占位符: $rel -> {{$tok}}"
    }
}
Write-Pass '占位符登记检查完成（未登记占位符会在此前逐条列为 FAIL）'

Write-Host '== 4. 脚本语法 =='
$psScripts = @('scripts/init.ps1', 'scripts/verify-template.ps1')
foreach ($rel in $psScripts) {
    $full = Join-Path $script:Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Add-Fail "缺少 PowerShell 脚本: $rel"; continue }
    $parsedAst = $null
    $errors = $null
    try { [void][System.Management.Automation.Language.Parser]::ParseFile($full, [ref]$parsedAst, [ref]$errors) } catch {
        Add-Fail "PowerShell 解析异常: $rel : $($_.Exception.Message)"; continue
    }
    if ($errors -and $errors.Count -gt 0) {
        foreach ($e in $errors) { Add-Fail "PowerShell 语法错误: $rel : $($e.Message)" }
    } else { Write-Pass "PowerShell 语法通过: $rel" }
}

function Find-BashPath {
    $cands = New-Object System.Collections.ArrayList
    if ($env:ProgramFiles) { [void]$cands.Add((Join-Path $env:ProgramFiles 'Git\bin\bash.exe')) }
    if (${env:ProgramFiles(x86)}) { [void]$cands.Add((Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe')) }
    $cmd = Get-Command bash -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) { [void]$cands.Add($cmd.Source) }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c } }
    return $null
}

$bashExe = Find-BashPath
if ($bashExe) {
    foreach ($rel in @('scripts/init.sh', 'scripts/verify-template.sh', '.agents/skills/git-commit/scripts/git-context')) {
        $full = Join-Path $script:Root ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Add-Fail "缺少 bash 脚本: $rel"; continue }
        $out = & $bashExe -n $full 2>&1
        if ($LASTEXITCODE -ne 0) {
            Add-Fail ("bash 语法错误: {0}: {1}" -f $rel, (($out | Out-String).Trim()))
        } else { Write-Pass "bash 语法通过: $rel" }
    }
} else {
    Add-Warn '依赖缺失：未找到可用的 bash，本次未覆盖 bash 语法检查（安装 Git Bash 并加入 PATH 后重跑）'
    Add-Uncovered 'bash 语法'
}

Write-Host '== 5. 模板仓库工作树泄漏扫描 =='
$textCount = 0
$safeTotal = 0
foreach ($f in $script:TemplateFiles) {
    if ($f.Length -gt 2097152) { continue }
    if (Test-BinaryFile $f.FullName) { continue }
    $rel = Get-RelPath $f.FullName
    $textCount++
    $rep = Invoke-LeakScanText (Read-TextFile $f.FullName) $rel
    $safeTotal += $rep.Safe
}
if ($safeTotal -gt 0) { Write-Info "安全占位符示例 $safeTotal 处（<TOKEN>、YOUR_TOKEN、`${TOKEN}`、example.invalid 等，不计为问题）" }
Write-Pass "工作树泄漏扫描完成：$textCount 个文本文件（硬失败与需人工复核项见上方逐条输出）"

Write-Host '== 6. 模板仓库 Git 历史泄漏扫描 =='
if (-not (Test-Path -LiteralPath (Join-Path $script:Root '.git'))) {
    Write-Info '模板仓库不是 Git 仓库，跳过 Git 历史泄漏扫描（初始化 Git 仓库后可重新运行本脚本）'
} else {
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCmd) {
        Add-Warn '依赖缺失：未找到 git 可执行文件，本次未覆盖 Git 历史泄漏扫描（安装 Git 并加入 PATH 后重跑）'
        Add-Uncovered 'Git 历史'
    } else {
    $revsRaw = & git -C $script:Root rev-list --all 2>$null
    if ($LASTEXITCODE -ne 0) {
        Add-Warn 'git rev-list --all 执行失败，本次未覆盖 Git 历史泄漏扫描'
        Add-Uncovered 'Git 历史'
    } else {
        $revs = @($revsRaw | Where-Object { $_ })
        $commitCount = 0
        $blobCount = 0
        $histSafe = 0
        foreach ($rev in $revs) {
            $commitCount++
            $paths = @(& git -C $script:Root -c core.quotepath=false ls-tree -r --name-only $rev 2>$null)
            foreach ($p in $paths) {
                if (-not $p) { continue }
                if ($p -match '(?i)\.(png|jpe?g|gif|ico|webp|pdf|zip|gz|7z|woff2?|db|sqlite3?|pyc)$') { continue }
                $blob = & git -C $script:Root -c core.quotepath=false show "${rev}:$p" 2>$null
                if ($LASTEXITCODE -ne 0) { continue }
                $txt = ($blob | Out-String)
                $blobCount++
                $rep = Invoke-LeakScanText $txt ("历史 " + $rev.Substring(0, [Math]::Min(8, $rev.Length)) + " $p")
                $histSafe += $rep.Safe
            }
        }
        if ($histSafe -gt 0) { Write-Info "Git 历史中的安全占位符示例 $histSafe 处（不计为问题）" }
        Write-Pass "Git 历史泄漏扫描完成：$commitCount 个提交、$blobCount 个文件版本"
    }
    }
}

# ---------- 7. 目标项目 ----------
if (-not [string]::IsNullOrWhiteSpace($TargetPath)) {
    Write-Host '== 7. 目标项目校验 =='
    try { $targetFull = Get-NormPath $TargetPath } catch { Add-Fail "无法解析目标路径: $TargetPath"; $targetFull = '' }
    if ($targetFull) {
        if (Test-IsUnder $targetFull $script:Root) {
            Add-Fail "目标路径不能是模板仓库自身或其子目录: $TargetPath"
        } elseif (-not (Test-Path -LiteralPath $targetFull -PathType Container)) {
            Add-Fail "目标路径不存在或不是目录: $TargetPath"
        } else {
            $docsRoot = 'docs'
            $migEnabled = $false
            $cfgPath = Join-Path $targetFull '.project-standards.yml'
            if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) {
                Add-Fail '目标项目缺少 .project-standards.yml'
            } else {
                $cfg = Read-TextFile $cfgPath
                foreach ($k in @('project_name', 'project_description', 'default_branch', 'protected_branches', 'compare_baseline', 'verify_command', 'verify_budget_seconds', 'docs_root')) {
                    if ($cfg -notmatch ('(?m)^' + [regex]::Escape($k) + ':')) { Add-Fail "目标配置缺少键: $k" }
                }
                if ($cfg -match '(?m)^docs_root:[ \t]*"([^"\r\n]+)"[ \t]*$') { $v = $Matches[1].Trim(); if ($v.Length -gt 0) { $docsRoot = $v } }
                if ($cfg -match '(?m)^migrations_dir:[ \t]*"([^"\r\n]+)"[ \t]*$') {
                    $mv = $Matches[1].Trim()
                    if ($mv.Length -gt 0) {
                        $migEnabled = $true
                        foreach ($k in @('migration_checksum_table', 'migration_runner', 'db_preview_command')) {
                            if ($cfg -notmatch ('(?m)^' + [regex]::Escape($k) + ':')) { Add-Fail "目标配置缺少键: $k" }
                        }
                    }
                }
                if ($cfg -notmatch '(?m)^verify_budget_seconds:[ \t]*[1-9][0-9]*[ \t]*$') { Add-Fail '目标配置 verify_budget_seconds 必须为正整数' }
                Write-Info "目标配置：docs_root=$docsRoot，迁移模块=$(if ($migEnabled) { '启用' } else { '未启用' })"
            }

            $manifest = Get-TargetManifest $docsRoot $migEnabled
            $managedCount = 0
            $targetSafe = 0
            foreach ($rel in $manifest) {
                $full = Join-Path $targetFull ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
                if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Add-Fail "目标项目缺少文件: $rel"; continue }
                $text = Read-TextFile $full
                if ($text.IndexOf($script:MarkerText, [StringComparison]::Ordinal) -lt 0) {
                    Add-Warn "目标文件不带模板管理标记（可能已被用户改写），跳过链接、占位符与泄漏扫描: $rel"
                    continue
                }
                $managedCount++
                if ($rel.EndsWith('.md')) { [void](Test-MarkdownLinks $full $rel $false) }
                $seen = @{}
                foreach ($m in [regex]::Matches($text, '\{\{([A-Z][A-Z0-9_]*)\}\}')) {
                    $tok = $m.Groups[1].Value
                    if ($seen.ContainsKey($tok)) { continue }
                    $seen[$tok] = $true
                    if ($deferredSet.ContainsKey($tok) -and $rel -eq "$docsRoot/versions/_template.md") { continue }
                    Add-Fail "目标文件残留未渲染占位符: $rel -> {{$tok}}"
                }
                if ($text.Contains('standards:if-') -or $text.Contains('standards:endif')) {
                    Add-Fail "目标文件残留条件块标记: $rel"
                }
                $rep = Invoke-LeakScanText $text ("目标 $rel")
                $targetSafe += $rep.Safe
            }
            if ($targetSafe -gt 0) { Write-Info "目标项目安全占位符示例 $targetSafe 处（不计为问题）" }
            Write-Pass "目标项目检查完成：$managedCount 个带管理标记的文件"
        }
    }
}

Write-Host ''
Write-Host ("总结: FAIL={0} WARN={1}" -f $script:FailCount, $script:WarnCount)
if ($script:Uncovered.Length -gt 0) { Write-Host ('本次未覆盖：' + $script:Uncovered) }
if ($script:FailCount -gt 0) {
    Write-Host '验证结果: 失败'
    exit 1
}
Write-Host '验证结果: 通过'
exit 0
