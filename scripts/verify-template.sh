#!/usr/bin/env bash
# project-standards-template 只读校验脚本（bash 版）。
# 检查结构清单、Markdown 相对链接、占位符登记、脚本语法、泄漏扫描（工作树与 Git 历史）
# 以及可选目标项目的生成结果。不执行任何 Git 写操作、依赖安装或发布命令。
set -u

usage() {
  cat <<'EOF'
用法:
  bash scripts/verify-template.sh [--template-root <模板仓库>] [--target <目标项目>]
退出码: 0 全部通过；1 存在硬失败；2 参数或环境错误。
EOF
}

FAIL=0
WARN=0
TEXT_COUNT=0
MD_COUNT=0
SAFE_TOTAL=0
UNCOVERED=""
MARKER_TEXT='managed-by: project-standards-template'

pass() { printf 'PASS  %s\n' "$1"; }
info() { printf 'INFO  %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1"; }
warn() { WARN=$((WARN + 1)); printf 'WARN  %s\n' "$1"; }
mark_uncovered() {
  if [ -n "${UNCOVERED:-}" ]; then UNCOVERED="$UNCOVERED / $1"; else UNCOVERED="$1"; fi
}

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit 2
ROOT_ARG=""
TARGET_ARG=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --template-root)
      [ "$#" -ge 2 ] || { echo '缺少 --template-root 的值' >&2; exit 2; }
      ROOT_ARG="$2"; shift 2 ;;
    --template-root=*) ROOT_ARG="${1#*=}"; shift ;;
    --target)
      [ "$#" -ge 2 ] || { echo '缺少 --target 的值' >&2; exit 2; }
      TARGET_ARG="$2"; shift 2 ;;
    --target=*) TARGET_ARG="${1#*=}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -n "$ROOT_ARG" ]; then
  [ -d "$ROOT_ARG" ] || { echo "FAIL  模板仓库目录不存在: $ROOT_ARG"; exit 2; }
  ROOT=$(cd "$ROOT_ARG" && pwd -P) || exit 2
else
  ROOT=$(cd "$SCRIPT_DIR/.." && pwd -P) || exit 2
fi

REGISTERED=(PROJECT_NAME PROJECT_DESCRIPTION DEFAULT_BRANCH PROTECTED_BRANCHES PROTECTED_BRANCHES_YAML INTEGRATION_BRANCH COMPARE_BASELINE VERIFY_COMMAND VERIFY_BUDGET_SECONDS DOCS_ROOT MIGRATIONS_DIR MIGRATION_CHECKSUM_TABLE MIGRATION_RUNNER DB_PREVIEW_COMMAND)
DEFERRED=(REQUIREMENT_ID BRANCH_NAME TARGET_BRANCH)

REQUIRED_FILES=(
  AGENTS.md CLAUDE.md GEMINI.md CODEX.md OPENCODE.md README.md
  .editorconfig .gitattributes .gitignore
  templates/AGENTS.md templates/CONTRIBUTING.md templates/README.md templates/project-config.example.yml
  docs/standards/README.md docs/standards/workspace.md docs/standards/git-workflow.md
  docs/standards/verification.md docs/standards/configuration-release.md
  docs/standards/external-integrations.md docs/standards/migration-immutability.md
  docs/versions/README.md docs/versions/_template.md
  .agents/skills/git-commit/SKILL.md
  .agents/skills/git-commit/references/branch-and-docs-rules.md
  .agents/skills/git-commit/references/commit-message-template.md
  .agents/skills/git-commit/references/project-detection.md
  .agents/skills/git-commit/scripts/git-context
  scripts/init.ps1 scripts/init.sh scripts/verify-template.ps1 scripts/verify-template.sh
)

is_registered() {
  local t
  for t in "${REGISTERED[@]}"; do [ "$t" = "$1" ] && return 0; done
  return 1
}

is_deferred() {
  local t
  for t in "${DEFERRED[@]}"; do [ "$t" = "$1" ] && return 0; done
  return 1
}

is_binary_file() {
  local f="$1"
  [ -s "$f" ] || return 1
  if od -An -v -tu1 -N 4096 "$f" 2>/dev/null | tr -s ' \n' ' ' | grep -Eq '(^| )0( |$)'; then
    return 0
  fi
  return 1
}

LINK_RE='\]\([[:space:]]*(<[^>]+>|[^)[:space:]]+)'

# ---------- Markdown 链接 ----------
check_md_links() {
  local full="$1" rel="$2" is_tpl="$3"
  local dir line t p rest full_resolved
  dir=$(dirname "$full")
  # 用一次 awk 预过滤围栏代码块与行内代码段，替代逐行 fork sed；检查范围与原实现一致。
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    rest="$line"
    while [[ "$rest" =~ $LINK_RE ]]; do
      t="${BASH_REMATCH[1]}"
      rest="${rest#*"${BASH_REMATCH[0]}"}"
      case "$t" in
        http://*|https://*|mailto:*|tel:*|data:*|'#'*) continue ;;
      esac
      if [ "${t:0:1}" = '<' ] && [ "${t: -1}" = '>' ]; then t="${t:1:${#t}-2}"; fi
      p="${t%%#*}"
      p="${p%%\?*}"
      [ -n "$p" ] || continue
      full_resolved=""
      if [ "$is_tpl" -eq 1 ] && [[ "$p" == '{{DOCS_ROOT}}/'* ]]; then
        local docroot_rest="${p#\{\{DOCS_ROOT\}\}/}"
        full_resolved="$ROOT/docs/$docroot_rest"
      elif [ "$is_tpl" -eq 1 ] && [ "$p" = '.project-standards.yml' ]; then
        full_resolved="$ROOT/templates/project-config.example.yml"
      elif [ "$is_tpl" -eq 1 ] && [[ "$p" == .agents/* ]]; then
        full_resolved="$ROOT/$p"
      else
        full_resolved="$dir/$p"
      fi
      if [ "$is_tpl" -eq 1 ]; then
        case "$full_resolved" in
          "$ROOT"/*) ;;
          *) fail "链接指向模板仓库之外: $rel -> $t"; continue ;;
        esac
      fi
      if [ ! -e "$full_resolved" ]; then
        fail "链接目标不存在: $rel -> $t"
      fi
    done
  done < <(awk '
    {
      trim = $0
      sub(/^[ \t]+/, "", trim)
      if (trim ~ /^```/ || trim ~ /^~~~/) { in_fence = !in_fence; next }
      if (in_fence) next
      gsub(/`[^`]*`/, "")
      if (index($0, "](") > 0) print
    }
  ' "$full")
}

# ---------- 泄漏扫描规则 ----------
# 硬失败关键词运行时拼接，避免校验脚本自身命中。
WORD_A=$(printf '\x63\x6e\x62')
HARD_WORDS=(
  "$WORD_A"
  "${WORD_A}.cool"
  'sailor-plot-'"squad"
  'sub'"2api"
  'aidance'"vid"
  'test'"hub"
  'hub.'"aidance"'vid'
  '魔力'"aihub"
)

HARD_REGEXES=(
  'JWT 形式令牌|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.'
  '私钥块|-----BEGIN [A-Z ]*PRIVATE KEY-----'
  '已知令牌前缀|(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,})'
  '带凭据的连接地址|[A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@]+:[^/[:space:]@]+@'
  '常见机器人回调真实地址|(hooks\.slack\.com/services/|qyapi\.weixin\.qq\.com/cgi-bin/webhook|oapi\.dingtalk\.com/robot/send\?access_token=|open\.feishu\.cn/open-apis/bot/v2/hook/)'
  '内网地址 10.x|(^|[^0-9])10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
  '内网地址 192.168.x|(^|[^0-9])192\.168\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
  '内网地址 172.16-31.x|(^|[^0-9])172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
  '长十六进制串|(^|[^0-9a-fA-F])[0-9a-fA-F]{32,}([^0-9a-fA-F]|$)'
)
ASSIGN_RE='(^|[^A-Za-z0-9_])(token|tokens|password|passwords|passwd|pwd|secret|secrets|webhook|webhooks|api[_-]?key|access[_-]?key|credentials?)[[:space:]]*[:=][[:space:]]*([^[:space:]]+)'
ASSIGN_MATCH_RE="$ASSIGN_RE"
BEARER_RE='Authorization[[:space:]]*:[[:space:]]*Bearer[[:space:]]+([A-Za-z0-9._~+/-]{8,})'

is_safe_value() {
  local v="$1"
  v="${v#\"}"; v="${v#\'}"
  v="${v%\"}"; v="${v%\'}"
  [[ "$v" =~ ^(YOUR_|your_|example\.invalid) ]] && return 0
  [[ "$v" == \<*\>* ]] && return 0
  [[ "$v" == '${'* ]] && return 0
  [[ "$v" == '{{'* ]] && return 0
  return 1
}

scan_file() {
  local file="$1" label="$2"
  local w hit line spec name pat content kw val tok ln
  local nocase_was_on=0
  local wordstr regexstr leak tag rest
  local -a leak_lines=()
  printf -v wordstr '%s ' "${HARD_WORDS[@]}"
  printf -v regexstr '%s\x1f' "${HARD_REGEXES[@]}"
  # 单次 awk 完成硬词、硬正则、高熵候选、Base64 与安全占位计数，等价于原先逐项的 grep 调用，
  # 避免在 Git Bash 下为每个模式各 fork 一次进程。
  while IFS= read -r leak; do leak_lines+=("$leak"); done < <(WORDS="$wordstr" REGEXES="$regexstr" awk '
    BEGIN {
      nw = split(ENVIRON["WORDS"], wa, " ")
      nr = split(ENVIRON["REGEXES"], ra, sprintf("%c", 31))
      for (i = 1; i <= nr; i++) {
        p = index(ra[i], "|")
        if (p > 0) { rname[i] = substr(ra[i], 1, p - 1); rpat[i] = substr(ra[i], p + 1) }
      }
    }
    {
      line = $0
      low = tolower(line)
      for (i = 1; i <= nw; i++) {
        if (!(i in wline) && wa[i] != "" && index(low, tolower(wa[i])) > 0) wline[i] = NR
      }
      for (i = 1; i <= nr; i++) {
        if (!(i in rline) && rpat[i] != "" && line ~ rpat[i]) rline[i] = NR
      }
      if (!tline) {
        s = line
        while (match(s, /[A-Za-z0-9_-]{28,}/)) {
          tok = substr(s, RSTART, RLENGTH)
          if (tok ~ /[a-z]/ && tok ~ /[A-Z]/ && tok ~ /[0-9]/) { tline = NR; break }
          s = substr(s, RSTART + RLENGTH)
        }
      }
      s = line
      while (match(s, /(YOUR_[A-Z][A-Z0-9_]+|<TOKEN>|<PASSWORD>|<INTERNAL_URL>|\$\{TOKEN\}|\{\{TOKEN\}\}|example\.invalid)/)) {
        safe++
        s = substr(s, RSTART + RLENGTH)
      }
      if (!b64 && line ~ /[A-Za-z0-9+\/]{48,}={0,2}/) b64 = 1
    }
    END {
      for (i = 1; i <= nw; i++) if (i in wline) print "W|" wa[i] "|" wline[i]
      for (i = 1; i <= nr; i++) if (i in rline) print "R|" rname[i] "|" rline[i]
      if (tline) print "T|" tline
      if (b64) print "B"
      print "S|" safe + 0
    }
  ' "$file" 2>/dev/null || true)
  for leak in "${leak_lines[@]}"; do
    tag="${leak%%|*}"
    rest="${leak#*|}"
    case "$tag" in
      W) line="${rest##*|}"; fail "泄漏扫描[$label]: 禁用词命中（第 $line 行）" ;;
      R) name="${rest%|*}"; line="${rest##*|}"; fail "泄漏扫描[$label]: $name（第 $line 行）" ;;
    esac
  done
  # 与 PowerShell 版的 (?i) 对齐：Bearer 与凭据赋值的关键字匹配大小写不敏感，
  # Bearer 令牌值也复用白名单判断（<TOKEN>、YOUR_*、${...}、{{...}}、example.invalid 视为安全示例）。
  shopt -q nocasematch && nocase_was_on=1
  shopt -s nocasematch
  while IFS= read -r hit; do
    line="${hit%%:*}"
    content="${hit#*:}"
    while [[ "$content" =~ $BEARER_RE ]]; do
      val="${BASH_REMATCH[1]}"
      content="${content#*"${BASH_REMATCH[0]}"}"
      if ! is_safe_value "$val"; then
        fail "泄漏扫描[$label]: 请求头 Bearer 令牌（第 $line 行）"
        break 2
      fi
    done
  done < <(grep -inE -e "$BEARER_RE" -- "$file" 2>/dev/null || true)
  while IFS= read -r hit; do
    line="${hit%%:*}"
    content="${hit#*:}"
    while [[ "$content" =~ $ASSIGN_MATCH_RE ]]; do
      kw="${BASH_REMATCH[2]}"
      val="${BASH_REMATCH[3]}"
      content="${content#*"${BASH_REMATCH[0]}"}"
      if ! is_safe_value "$val"; then
        fail "泄漏扫描[$label]: 疑似凭据赋值 $kw（第 $line 行）"
        break
      fi
    done
  done < <(grep -niE -e "$ASSIGN_RE" -- "$file" 2>/dev/null || true)
  [ "$nocase_was_on" -eq 1 ] || shopt -u nocasematch
  for leak in "${leak_lines[@]}"; do
    tag="${leak%%|*}"
    rest="${leak#*|}"
    case "$tag" in
      T) warn "需人工复核[$label]: 高熵随机长串（第 ${rest} 行）" ;;
      B) warn "需人工复核[$label]: 较长 Base64 样式串" ;;
      S) SAFE_TOTAL=$((SAFE_TOTAL + rest)) ;;
    esac
  done
}

echo '== 1. 模板仓库结构 =='
TEMPLATE_FILES=()
while IFS= read -r f; do
  [ -n "$f" ] && TEMPLATE_FILES+=("$f")
done < <(find "$ROOT" \( -path "$ROOT/.git" -o -path "$ROOT/.git/*" \) -prune -o -type f -print 2>/dev/null | LC_ALL=C sort)
missing=0
for rel in "${REQUIRED_FILES[@]}"; do
  full="$ROOT/$rel"
  if [ ! -f "$full" ]; then fail "缺少必需文件: $rel"; missing=$((missing + 1)); continue; fi
  if [ ! -s "$full" ]; then fail "必需文件为空: $rel"; missing=$((missing + 1)); fi
done
if [ "$missing" -eq 0 ]; then pass "结构检查通过：${#REQUIRED_FILES[@]} 个必需文件均存在且非空"; fi

echo '== 2. Markdown 相对链接 =='
for f in "${TEMPLATE_FILES[@]}"; do
  case "$f" in *.md) ;; *) continue ;; esac
  rel="${f#"$ROOT"/}"
  MD_COUNT=$((MD_COUNT + 1))
  check_md_links "$f" "$rel" 1
done
info "模板仓库检查 Markdown 文件 $MD_COUNT 个"

echo '== 3. 占位符登记 =='
CFG_TPL="$ROOT/templates/project-config.example.yml"
if [ -f "$CFG_TPL" ]; then
  for t in "${REGISTERED[@]}"; do
    if ! grep -qF -e "{{$t}}" -- "$CFG_TPL"; then
      fail "配置清单未登记必需占位符: $t"
    fi
  done
fi
for f in "${TEMPLATE_FILES[@]}"; do
  rel="${f#"$ROOT"/}"
  case "$rel" in scripts/*) continue ;; esac
  if is_binary_file "$f"; then continue; fi
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    t="${tok:2:$((${#tok} - 4))}"
    if is_registered "$t"; then continue; fi
    if is_deferred "$t" && [ "$rel" = 'docs/versions/_template.md' ]; then continue; fi
    fail "未登记或不允许出现的占位符: $rel -> $tok"
  done < <(LC_ALL=C grep -oE '\{\{[A-Z][A-Z0-9_]*\}\}' -- "$f" 2>/dev/null | LC_ALL=C sort -u || true)
done
pass '占位符登记检查完成（未登记占位符见上方逐条 FAIL）'

echo '== 4. 脚本语法 =='
find_pwsh() {
  local c
  for c in pwsh powershell; do
    if command -v "$c" >/dev/null 2>&1; then command -v "$c"; return 0; fi
  done
  return 1
}
PWSH_BIN=$(find_pwsh || true)
if [ -n "$PWSH_BIN" ]; then
  for rel in scripts/init.ps1 scripts/verify-template.ps1; do
    full="$ROOT/$rel"
    if [ ! -f "$full" ]; then fail "缺少 PowerShell 脚本: $rel"; continue; fi
    if command -v cygpath >/dev/null 2>&1; then native=$(cygpath -w "$full"); else native="$full"; fi
    esc="${native//\'/\'\'}"
    if out=$("$PWSH_BIN" -NoProfile -NonInteractive -Command "\$a=\$null;\$e=\$null;[void][System.Management.Automation.Language.Parser]::ParseFile('$esc',[ref]\$a,[ref]\$e); if(\$e -and \$e.Count -gt 0){ \$e | ForEach-Object { \$_.Message }; exit 1 }" 2>&1); then
      pass "PowerShell 语法通过: $rel"
    else
      fail "PowerShell 语法错误: $rel : $out"
    fi
  done
else
  warn '依赖缺失：未找到 pwsh/powershell，本次未覆盖 PowerShell 语法解析（安装 PowerShell 并加入 PATH 后重跑）'
  mark_uncovered 'PowerShell 语法'
fi
for rel in scripts/init.sh scripts/verify-template.sh .agents/skills/git-commit/scripts/git-context; do
  full="$ROOT/$rel"
  if [ ! -f "$full" ]; then fail "缺少 bash 脚本: $rel"; continue; fi
  if out=$(bash -n "$full" 2>&1); then
    pass "bash 语法通过: $rel"
  else
    fail "bash 语法错误: $rel : $out"
  fi
done

echo '== 5. 模板仓库工作树泄漏扫描 =='
for f in "${TEMPLATE_FILES[@]}"; do
  rel="${f#"$ROOT"/}"
  if is_binary_file "$f"; then continue; fi
  TEXT_COUNT=$((TEXT_COUNT + 1))
  scan_file "$f" "$rel"
done
if [ "$SAFE_TOTAL" -gt 0 ]; then info "安全占位符示例 $SAFE_TOTAL 处（<TOKEN>、YOUR_TOKEN、\${TOKEN}、example.invalid 等，不计为问题）"; fi
pass "工作树泄漏扫描完成：$TEXT_COUNT 个文本文件（硬失败与需人工复核项见上方逐条输出）"

echo '== 6. 模板仓库 Git 历史泄漏扫描 =='
if [ ! -e "$ROOT/.git" ]; then
  info '模板仓库不是 Git 仓库，跳过 Git 历史泄漏扫描（初始化 Git 仓库后可重新运行本脚本）'
elif ! command -v git >/dev/null 2>&1; then
  warn '依赖缺失：未找到 git 可执行文件，本次未覆盖 Git 历史泄漏扫描（安装 Git 并加入 PATH 后重跑）'
  mark_uncovered 'Git 历史'
else
  if ! revs=$(git -C "$ROOT" rev-list --all 2>/dev/null); then
    warn 'git rev-list --all 执行失败，本次未覆盖 Git 历史泄漏扫描'
    mark_uncovered 'Git 历史'
  else
    commits=0; blobs=0; hist_safe_before=$SAFE_TOTAL
    while IFS= read -r rev; do
      [ -n "$rev" ] || continue
      commits=$((commits + 1))
      short="${rev:0:8}"
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        case "$p" in
          *.png|*.PNG|*.jpg|*.jpeg|*.gif|*.ico|*.webp|*.pdf|*.zip|*.gz|*.7z|*.woff|*.woff2|*.db|*.sqlite|*.sqlite3|*.pyc) continue ;;
        esac
        blobtmp=$(mktemp "${TMPDIR:-/tmp}/verify-leak.XXXXXX" 2>/dev/null) || { warn '无法创建临时文件，跳过剩余历史扫描'; mark_uncovered 'Git 历史'; break 2; }
        if git -C "$ROOT" -c core.quotepath=false show "${rev}:$p" > "$blobtmp" 2>/dev/null; then
          blobs=$((blobs + 1))
          scan_file "$blobtmp" "历史 $short $p"
        fi
        rm -f "$blobtmp"
      done < <(git -C "$ROOT" -c core.quotepath=false ls-tree -r --name-only "$rev" 2>/dev/null || true)
    done < <(printf '%s\n' "$revs")
    hist_safe=$((SAFE_TOTAL - hist_safe_before))
    if [ "$hist_safe" -gt 0 ]; then info "Git 历史中的安全占位符示例 $hist_safe 处（不计为问题）"; fi
    pass "Git 历史泄漏扫描完成：$commits 个提交、$blobs 个文件版本"
  fi
fi

# ---------- 7. 目标项目 ----------
if [ -n "$TARGET_ARG" ]; then
  echo '== 7. 目标项目校验 =='
  if [ ! -d "$TARGET_ARG" ]; then
    fail "目标路径不存在或不是目录: $TARGET_ARG"
  else
    TARGET_ABS=$(cd "$TARGET_ARG" && pwd -P) || TARGET_ABS=""
    if [ -z "$TARGET_ABS" ]; then
      fail "无法解析目标路径: $TARGET_ARG"
    elif [ "$TARGET_ABS" = "$ROOT" ] || [[ "$TARGET_ABS" == "$ROOT/"* ]]; then
      fail "目标路径不能是模板仓库自身或其子目录: $TARGET_ARG"
    else
      docs_root='docs'
      mig_enabled=0
      cfg_path="$TARGET_ABS/.project-standards.yml"
      if [ ! -f "$cfg_path" ]; then
        fail '目标项目缺少 .project-standards.yml'
      else
        for k in project_name project_description default_branch protected_branches compare_baseline verify_command verify_budget_seconds docs_root; do
          if ! grep -qE "^${k}:" -- "$cfg_path"; then fail "目标配置缺少键: $k"; fi
        done
        v=$(sed -nE 's/^docs_root:[[:space:]]*"([^"]+)"[[:space:]]*$/\1/p' "$cfg_path" | head -n 1 | tr -d '\r')
        [ -n "$v" ] && docs_root="$v"
        mv=$(sed -nE 's/^migrations_dir:[[:space:]]*"([^"]+)"[[:space:]]*$/\1/p' "$cfg_path" | head -n 1 | tr -d '\r')
        if [ -n "$mv" ]; then
          mig_enabled=1
          for k in migration_checksum_table migration_runner db_preview_command; do
            if ! grep -qE "^${k}:" -- "$cfg_path"; then fail "目标配置缺少键: $k"; fi
          done
        fi
        if ! grep -qE '^verify_budget_seconds:[[:space:]]*[1-9][0-9]*[[:space:]]*$' -- "$cfg_path"; then
          fail '目标配置 verify_budget_seconds 必须为正整数'
        fi
        if [ "$mig_enabled" -eq 1 ]; then mig_label='启用'; else mig_label='未启用'; fi
        info "目标配置：docs_root=$docs_root，迁移模块=$mig_label"
      fi
      MANIFEST=(
        AGENTS.md CLAUDE.md GEMINI.md CODEX.md OPENCODE.md CONTRIBUTING.md README.md .project-standards.yml
        .editorconfig .gitattributes .gitignore
        "$docs_root/standards/README.md" "$docs_root/standards/workspace.md" "$docs_root/standards/git-workflow.md"
        "$docs_root/standards/verification.md" "$docs_root/standards/configuration-release.md"
        "$docs_root/standards/external-integrations.md"
      )
      if [ "$mig_enabled" -eq 1 ]; then MANIFEST+=("$docs_root/standards/migration-immutability.md"); fi
      MANIFEST+=(
        "$docs_root/versions/README.md" "$docs_root/versions/_template.md"
        .agents/skills/git-commit/SKILL.md
        .agents/skills/git-commit/references/branch-and-docs-rules.md
        .agents/skills/git-commit/references/commit-message-template.md
        .agents/skills/git-commit/references/project-detection.md
        .agents/skills/git-commit/scripts/git-context
      )
      managed_count=0
      for rel in "${MANIFEST[@]}"; do
        full="$TARGET_ABS/$rel"
        if [ ! -f "$full" ]; then fail "目标项目缺少文件: $rel"; continue; fi
        if ! grep -qF -e "$MARKER_TEXT" -- "$full"; then
          warn "目标文件不带模板管理标记（可能已被用户改写），跳过链接、占位符与泄漏扫描: $rel"
          continue
        fi
        managed_count=$((managed_count + 1))
        case "$rel" in *.md) check_md_links "$full" "$rel" 0 ;; esac
        while IFS= read -r tok; do
          [ -n "$tok" ] || continue
          t="${tok:2:$((${#tok} - 4))}"
          if is_registered "$t"; then
            fail "目标文件残留未渲染占位符: $rel -> $tok"
          elif is_deferred "$t" && [ "$rel" = "$docs_root/versions/_template.md" ]; then
            :
          else
            fail "目标文件残留未渲染占位符: $rel -> $tok"
          fi
        done < <(LC_ALL=C grep -oE '\{\{[A-Z][A-Z0-9_]*\}\}' -- "$full" 2>/dev/null | LC_ALL=C sort -u || true)
        if grep -q -e 'standards:if-' -e 'standards:endif' -- "$full"; then
          fail "目标文件残留条件块标记: $rel"
        fi
        scan_file "$full" "目标 $rel"
      done
      pass "目标项目检查完成：$managed_count 个带管理标记的文件"
    fi
  fi
fi

echo ''
echo "总结: FAIL=$FAIL WARN=$WARN"
if [ -n "${UNCOVERED:-}" ]; then echo "本次未覆盖：$UNCOVERED"; fi
if [ "$FAIL" -gt 0 ]; then
  echo '验证结果: 失败'
  exit 1
fi
echo '验证结果: 通过'
exit 0
