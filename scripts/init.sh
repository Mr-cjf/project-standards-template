#!/usr/bin/env bash
# 项目规范模板初始化脚本（POSIX sh 风格，在 bash 下运行）。
# 只读模板、写目标项目；不执行 git 写操作、不安装依赖、不发布。
set -uo pipefail

MARKER_TEXT="managed-by: project-standards-template"
MD_MARKER="<!-- ${MARKER_TEXT} -->"
HASH_MARKER="# ${MARKER_TEXT}"

die() { printf '错误: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*"; }

usage() {
  cat <<'EOF'
用法: bash scripts/init.sh --target <目录> --project-name <名称> [选项]

必填:
  --target, -t <目录>             目标项目目录（不存在时创建；不能是模板仓库自身或其子目录）
  --project-name <名称>           项目名称（写入 AGENTS.md、README.md、配置）

可选:
  --project-description <文本>    项目描述（默认: <项目名称> 项目）
  --default-branch <分支>         默认分支（默认: main）
  --protected-branches <列表>     保护分支，逗号分隔，可含 * 模式（默认: 仅默认分支）
  --integration-branch <分支>     集成分支；未提供时生成文档自动移除集成分支相关段落
  --compare-baseline <引用>       对比基线（默认: origin/<默认分支>）
  --verify-command <命令>         项目验证命令，只记录不执行（默认: 未声明提示）
  --verify-budget-seconds <秒>    整轮验证预算，整数 1..86400（默认: 180）
  --docs-root <目录名>            规范目录名，单个路径段（默认: docs）
  --migrations-dir <相对路径>     启用迁移模块并记录迁移目录；未提供则跳过迁移规范与相关段落
  --migration-checksum-table <表> 迁移校验表名（启用时默认: schema_migrations）
  --migration-runner <命令>       迁移执行命令（启用时默认: 占位提示）
  --db-preview-command <命令>     隔离库预演命令（启用时默认: 占位提示）
  --force                         仅覆盖带模板管理标记的文件；无标记文件永不覆盖
  -h, --help                      显示帮助

退出码: 0 成功（含全部未变更）; 1 参数/校验/写入失败; 2 存在冲突未覆盖（其余文件已处理）
EOF
}

TARGET_INPUT=""; PROJECT_NAME=""; PROJECT_DESCRIPTION=""; DEFAULT_BRANCH="main"
PROTECTED_INPUT=""; INTEGRATION_BRANCH=""; COMPARE_BASELINE=""; VERIFY_COMMAND=""
VERIFY_BUDGET_SECONDS="180"; DOCS_ROOT="docs"; MIGRATIONS_DIR=""
MIGRATION_CHECKSUM_TABLE="schema_migrations"; MIGRATION_RUNNER=""; DB_PREVIEW_COMMAND=""
FORCE=0
PROTECTED_GIVEN=0

need_value() { [ "$#" -ge 2 ] || die "参数 $1 缺少取值"; }

while [ "$#" -gt 0 ]; do
  key="$1"; val=""
  case "$key" in
    -h|--help) usage; exit 0 ;;
    --force) FORCE=1; shift; continue ;;
    --*=*) val="${key#*=}"; key="${key%%=*}"; shift ;;
    -t|--target|--project-name|--project-description|--default-branch|--protected-branches|--integration-branch|--compare-baseline|--verify-command|--verify-budget-seconds|--docs-root|--migrations-dir|--migration-checksum-table|--migration-runner|--db-preview-command)
      need_value "$key" "${2-}"; val="$2"; shift 2 ;;
    *) die "未知参数: $key（使用 --help 查看用法）" ;;
  esac
  case "$key" in
    -t|--target) TARGET_INPUT="$val" ;;
    --project-name) PROJECT_NAME="$val" ;;
    --project-description) PROJECT_DESCRIPTION="$val" ;;
    --default-branch) DEFAULT_BRANCH="$val" ;;
    --protected-branches) PROTECTED_INPUT="$val"; PROTECTED_GIVEN=1 ;;
    --integration-branch) INTEGRATION_BRANCH="$val" ;;
    --compare-baseline) COMPARE_BASELINE="$val" ;;
    --verify-command) VERIFY_COMMAND="$val" ;;
    --verify-budget-seconds) VERIFY_BUDGET_SECONDS="$val" ;;
    --docs-root) DOCS_ROOT="$val" ;;
    --migrations-dir) MIGRATIONS_DIR="$val" ;;
    --migration-checksum-table) MIGRATION_CHECKSUM_TABLE="$val" ;;
    --migration-runner) MIGRATION_RUNNER="$val" ;;
    --db-preview-command) DB_PREVIEW_COMMAND="$val" ;;
    *) die "未知参数: $key" ;;
  esac
done

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# 读取文件为变量，保留末尾换行；统一为 LF。
read_file_text() {
  FILE_TEXT="$(cat -- "$1"; printf x)" || die "无法读取文件: $1"
  FILE_TEXT="${FILE_TEXT%x}"
  FILE_TEXT="${FILE_TEXT//$'\r'/}"
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)" || die "无法定位脚本目录"
TEMPLATE_ROOT="$(cd -- "$SCRIPT_DIR/.." >/dev/null 2>&1 && pwd -P)" || die "无法定位模板仓库根目录"

[ -n "$TARGET_INPUT" ] || die "必须提供 --target"
[ -n "$PROJECT_NAME" ] || die "必须提供 --project-name"
mkdir -p -- "$TARGET_INPUT" || die "无法创建目标目录: $TARGET_INPUT"
TARGET_DIR="$(cd -- "$TARGET_INPUT" >/dev/null 2>&1 && pwd -P)" || die "无法进入目标目录: $TARGET_INPUT"

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
root_cmp="$(lower "$TEMPLATE_ROOT")"; target_cmp="$(lower "$TARGET_DIR")"
case "$target_cmp" in
  "$root_cmp"|"$root_cmp"/*) die "目标路径不能是模板仓库自身或其子目录: $TARGET_DIR" ;;
esac

check_generic() {
  local name="$1" val="$2" max="${3:-2000}"
  if printf '%s' "$val" | LC_ALL=C grep -q '[[:cntrl:]]'; then die "参数 $name 含换行或控制字符"; fi
  case "$val" in *'{{'*|*'}}'*) die "参数 $name 不得包含模板定界符" ;; esac
  [ "${#val}" -le "$max" ] || die "参数 $name 过长（上限 $max 字符）"
}

is_branch_name() {
  local v="$1"
  [[ "$v" =~ ^[A-Za-z0-9][A-Za-z0-9._/_-]*$ ]] || return 1
  [ "${#v}" -le 200 ] || return 1
  case "$v" in *..*|*//*|*/.|*/.lock|*//|*./|*.lock|*/|*.) return 1 ;; esac
  [[ "$v" == *"/."* ]] && return 1
  return 0
}

is_protected_pattern() {
  local v="$1"
  [[ "$v" =~ ^[A-Za-z0-9][A-Za-z0-9._/*_-]*$ ]] || return 1
  [ "${#v}" -le 200 ] || return 1
  case "$v" in *..*|*//*|*/.) return 1 ;; esac
  [[ "$v" == *"/."* ]] && return 1
  [[ "$v" == *.lock ]] && return 1
  return 0
}

PROJECT_NAME="$(trim "$PROJECT_NAME")"
PROJECT_DESCRIPTION="$(trim "$PROJECT_DESCRIPTION")"
DEFAULT_BRANCH="$(trim "$DEFAULT_BRANCH")"
INTEGRATION_BRANCH="$(trim "$INTEGRATION_BRANCH")"
COMPARE_BASELINE="$(trim "$COMPARE_BASELINE")"
VERIFY_COMMAND="$(trim "$VERIFY_COMMAND")"
VERIFY_BUDGET_SECONDS="$(trim "$VERIFY_BUDGET_SECONDS")"
DOCS_ROOT="$(trim "$DOCS_ROOT")"
MIGRATIONS_DIR="$(trim "$MIGRATIONS_DIR")"
MIGRATION_CHECKSUM_TABLE="$(trim "$MIGRATION_CHECKSUM_TABLE")"
MIGRATION_RUNNER="$(trim "$MIGRATION_RUNNER")"
DB_PREVIEW_COMMAND="$(trim "$DB_PREVIEW_COMMAND")"

[ -n "$PROJECT_NAME" ] || die "项目名称不能为空"
check_generic "project-name" "$PROJECT_NAME" 200
check_generic "project-description" "$PROJECT_DESCRIPTION" 2000
[ -n "$PROJECT_DESCRIPTION" ] || PROJECT_DESCRIPTION="${PROJECT_NAME} 项目"
[ -n "$VERIFY_COMMAND" ] || VERIFY_COMMAND="未声明（请在 .project-standards.yml 中补充 verify_command）"
check_generic "verify-command" "$VERIFY_COMMAND" 2000

check_generic "default-branch" "$DEFAULT_BRANCH" 200
is_branch_name "$DEFAULT_BRANCH" || die "默认分支名称不合法: $DEFAULT_BRANCH"
if [ -n "$INTEGRATION_BRANCH" ]; then
  check_generic "integration-branch" "$INTEGRATION_BRANCH" 200
  is_branch_name "$INTEGRATION_BRANCH" || die "集成分支名称不合法: $INTEGRATION_BRANCH"
fi
[ -n "$COMPARE_BASELINE" ] || COMPARE_BASELINE="origin/${DEFAULT_BRANCH}"
check_generic "compare-baseline" "$COMPARE_BASELINE" 200
is_branch_name "$COMPARE_BASELINE" || die "对比基线引用不合法（仅允许分支/远程引用形式）: $COMPARE_BASELINE"

[[ "$VERIFY_BUDGET_SECONDS" =~ ^[0-9]+$ ]] || die "验证预算必须是正整数秒"
VERIFY_BUDGET_NUM=$((10#$VERIFY_BUDGET_SECONDS))
{ [ "$VERIFY_BUDGET_NUM" -ge 1 ] && [ "$VERIFY_BUDGET_NUM" -le 86400 ]; } || die "验证预算超出范围 1..86400"
VERIFY_BUDGET_SECONDS="$VERIFY_BUDGET_NUM"

[[ "$DOCS_ROOT" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "规范目录名只能是单个路径段（字母数字开头，可含 . _ -）"
[ "${#DOCS_ROOT}" -le 64 ] || die "规范目录名过长"

PROTECTED_LIST=()
if [ "$PROTECTED_GIVEN" = 1 ] && [ -n "$PROTECTED_INPUT" ]; then
  IFS=',' read -r -a _raw_protected <<< "$PROTECTED_INPUT"
  for item in "${_raw_protected[@]}"; do
    item="$(trim "$item")"
    [ -n "$item" ] || continue
    check_generic "protected-branches" "$item" 200
    is_protected_pattern "$item" || die "保护分支模式不合法: $item"
    _seen=0
    for existing in "${PROTECTED_LIST[@]}"; do [ "$existing" = "$item" ] && _seen=1 && break; done
    [ "$_seen" = 1 ] || PROTECTED_LIST+=("$item")
  done
fi
if [ "${#PROTECTED_LIST[@]}" -eq 0 ]; then PROTECTED_LIST=("$DEFAULT_BRANCH"); fi
PROTECTED_DISPLAY="$(IFS=','; _s="${PROTECTED_LIST[*]}"; printf '%s' "${_s//,/, }")"
PROTECTED_YAML=""
for item in "${PROTECTED_LIST[@]}"; do
  [ -n "$PROTECTED_YAML" ] && PROTECTED_YAML+=", "
  PROTECTED_YAML+="\"${item}\""
done

if [ -n "$MIGRATIONS_DIR" ]; then
  MIGRATIONS_DIR="${MIGRATIONS_DIR%/}"
  [[ "$MIGRATIONS_DIR" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]] || die "迁移目录必须是相对路径（正斜杠分隔，不允许 .. 或绝对路径）"
  IFS='/' read -r -a _segs <<< "$MIGRATIONS_DIR"
  for seg in "${_segs[@]}"; do case "$seg" in .|..|'') die "迁移目录包含非法路径段" ;; esac; done
  [ "${#MIGRATIONS_DIR}" -le 200 ] || die "迁移目录过长"
  USE_MIGRATIONS=1
  check_generic "migration-checksum-table" "$MIGRATION_CHECKSUM_TABLE" 128
  [[ "$MIGRATION_CHECKSUM_TABLE" =~ ^[A-Za-z_][A-Za-z0-9_.]*$ ]] || die "迁移校验表名不合法"
  [ -n "$MIGRATION_RUNNER" ] || MIGRATION_RUNNER="项目迁移命令（由目标项目配置声明）"
  [ -n "$DB_PREVIEW_COMMAND" ] || DB_PREVIEW_COMMAND="项目隔离库预演命令（由目标项目配置声明）"
  check_generic "migration-runner" "$MIGRATION_RUNNER" 1000
  check_generic "db-preview-command" "$DB_PREVIEW_COMMAND" 1000
else
  USE_MIGRATIONS=0
  MIGRATION_CHECKSUM_TABLE=""; MIGRATION_RUNNER=""; DB_PREVIEW_COMMAND=""
fi
if [ -n "$INTEGRATION_BRANCH" ]; then USE_INTEGRATION=1; else USE_INTEGRATION=0; fi

# 敏感值探测：只报告参数名，不回显取值。
shopt -s nocasematch
is_sensitive_value() {
  local v="$1" word w upper
  [ -n "$v" ] || return 1
  printf '%s' "$v" | grep -Eq 'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.' && return 0
  printf '%s' "$v" | grep -Eq '[A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@]+:[^/[:space:]@]+@' && return 0
  printf '%s' "$v" | grep -Eq -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' && return 0
  printf '%s' "$v" | grep -Eq '(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,})' && return 0
  printf '%s' "$v" | grep -Eq 'Bearer[[:space:]]+[A-Za-z0-9._~+/-]{12,}=*' && return 0
  local re='(^|[^A-Za-z0-9_])(token|tokens|password|passwords|passwd|pwd|secret|secrets|webhook|webhooks|api[_-]?key|access[_-]?key|credentials?)[[:space:]]*[:=][[:space:]]*["'\'']?([^[:space:]"'\'']+)'
  if [[ "$v" =~ $re ]]; then
    local found="${BASH_REMATCH[3]}"
    case "$found" in
      \<*|\$\{*|\{\{*|example.invalid*) ;;
      *) upper="$(printf '%s' "$found" | tr '[:lower:]' '[:upper:]')"; case "$upper" in YOUR_*|EXAMPLE.INVALID*) ;; *) return 0 ;; esac ;;
    esac
  fi
  printf '%s' "$v" | grep -Eq '(^|[^0-9A-Fa-f])[0-9A-Fa-f]{32,}([^0-9A-Fa-f]|$)' && return 0
  local -a _words=()
  IFS=$' \t\n' read -r -a _words <<< "$v"
  for word in "${_words[@]}"; do
    w="${word//\"/}"; w="${w//\'/}"
    if [ "${#w}" -ge 32 ] && [[ "$w" =~ ^[A-Za-z0-9+/=_-]+$ ]] && [[ "$w" =~ [A-Z] ]] && [[ "$w" =~ [a-z] ]] && [[ "$w" =~ [0-9] ]]; then
      return 0
    fi
  done
  return 1
}
shopt -u nocasematch

SENSITIVE_NAMES=()
scan_param() { if is_sensitive_value "$2"; then SENSITIVE_NAMES+=("$1"); fi; }
scan_param "project-name" "$PROJECT_NAME"
scan_param "project-description" "$PROJECT_DESCRIPTION"
scan_param "default-branch" "$DEFAULT_BRANCH"
scan_param "protected-branches" "$PROTECTED_DISPLAY"
scan_param "integration-branch" "$INTEGRATION_BRANCH"
scan_param "compare-baseline" "$COMPARE_BASELINE"
scan_param "verify-command" "$VERIFY_COMMAND"
scan_param "verify-budget-seconds" "$VERIFY_BUDGET_SECONDS"
scan_param "docs-root" "$DOCS_ROOT"
scan_param "migrations-dir" "$MIGRATIONS_DIR"
scan_param "migration-checksum-table" "$MIGRATION_CHECKSUM_TABLE"
scan_param "migration-runner" "$MIGRATION_RUNNER"
scan_param "db-preview-command" "$DB_PREVIEW_COMMAND"
if [ "${#SENSITIVE_NAMES[@]}" -gt 0 ]; then
  die "以下参数疑似包含凭据或敏感值，已拒绝写入（不回显具体值）: ${SENSITIVE_NAMES[*]}"
fi

# 渲染：先处理条件块，再替换已登记占位符。
render_conditions() {
  local text="$1" line tag open="" active=1
  COND_OUT=""
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^[[:space:]]*\<\!--[[:space:]]*standards:(if-integration|if-no-integration|if-migrations|if-no-migrations|endif)[[:space:]]*\-\-\>[[:space:]]*$ ]]; then
      tag="${BASH_REMATCH[1]}"
      if [ "$tag" = "endif" ]; then
        [ -n "$open" ] || die "发现没有起始标记的 standards:endif"
        open=""; active=1; continue
      fi
      [ -z "$open" ] || die "条件块不支持嵌套: $tag"
      open="$tag"
      case "$tag" in
        if-integration) [ "$USE_INTEGRATION" = 1 ] && active=1 || active=0 ;;
        if-no-integration) [ "$USE_INTEGRATION" = 0 ] && active=1 || active=0 ;;
        if-migrations) [ "$USE_MIGRATIONS" = 1 ] && active=1 || active=0 ;;
        if-no-migrations) [ "$USE_MIGRATIONS" = 0 ] && active=1 || active=0 ;;
      esac
      continue
    fi
    case "$line" in *"standards:if-"*|*"standards:endif"*) die "无法识别的条件标记: $line" ;; esac
    [ "$active" = 1 ] && COND_OUT+="$line"$'\n'
  done < <(printf '%s' "$text")
  [ -z "$open" ] || die "条件块未闭合: $open"
}

apply_tokens() {
  RENDERED="${1//'{{PROJECT_NAME}}'/$PROJECT_NAME}"
  RENDERED="${RENDERED//'{{PROJECT_DESCRIPTION}}'/$PROJECT_DESCRIPTION}"
  RENDERED="${RENDERED//'{{DEFAULT_BRANCH}}'/$DEFAULT_BRANCH}"
  RENDERED="${RENDERED//'{{PROTECTED_BRANCHES}}'/$PROTECTED_DISPLAY}"
  RENDERED="${RENDERED//'{{PROTECTED_BRANCHES_YAML}}'/$PROTECTED_YAML}"
  RENDERED="${RENDERED//'{{INTEGRATION_BRANCH}}'/$INTEGRATION_BRANCH}"
  RENDERED="${RENDERED//'{{COMPARE_BASELINE}}'/$COMPARE_BASELINE}"
  RENDERED="${RENDERED//'{{VERIFY_COMMAND}}'/$VERIFY_COMMAND}"
  RENDERED="${RENDERED//'{{VERIFY_BUDGET_SECONDS}}'/$VERIFY_BUDGET_SECONDS}"
  RENDERED="${RENDERED//'{{DOCS_ROOT}}'/$DOCS_ROOT}"
  if [ "$USE_MIGRATIONS" = 1 ]; then
    RENDERED="${RENDERED//'{{MIGRATIONS_DIR}}'/$MIGRATIONS_DIR}"
    RENDERED="${RENDERED//'{{MIGRATION_CHECKSUM_TABLE}}'/$MIGRATION_CHECKSUM_TABLE}"
    RENDERED="${RENDERED//'{{MIGRATION_RUNNER}}'/$MIGRATION_RUNNER}"
    RENDERED="${RENDERED//'{{DB_PREVIEW_COMMAND}}'/$DB_PREVIEW_COMMAND}"
  fi
}

check_residual() {
  local label="$1" toks tok
  toks="$(printf '%s' "$RENDERED" | grep -Eo '\{\{[A-Z][A-Z0-9_]*\}\}' | sort -u || true)"
  [ -n "$toks" ] || return 0
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if [ "$label" = "$DOCS_ROOT/versions/_template.md" ]; then
      case "$tok" in '{{REQUIREMENT_ID}}'|'{{BRANCH_NAME}}'|'{{TARGET_BRANCH}}') continue ;; esac
    fi
    die "模板渲染后仍有未识别或未替换的占位符: $label -> $tok"
  done <<< "$toks"
}

declare -a FILE_ORDER=()
declare -A NEW_CONTENT=()
add_file() { FILE_ORDER+=("$1"); NEW_CONTENT["$1"]="$2"; }

enqueue_render_md() {
  local src="$1" dest="$2" append_marker="${3:-0}"
  [ -f "$TEMPLATE_ROOT/$src" ] || die "缺少模板源文件: $src"
  read_file_text "$TEMPLATE_ROOT/$src"
  render_conditions "$FILE_TEXT"
  apply_tokens "$COND_OUT"
  check_residual "$dest"
  if [ "$append_marker" = 1 ]; then
    case "$RENDERED" in *$'\n') ;; *) RENDERED+=$'\n' ;; esac
    RENDERED+="$MD_MARKER"$'\n'
  else
    RENDERED="$MD_MARKER"$'\n'"$RENDERED"
  fi
  add_file "$dest" "$RENDERED"
}

enqueue_hash_file() {
  local src="$1" dest="$2"
  [ -f "$TEMPLATE_ROOT/$src" ] || die "缺少模板源文件: $src"
  read_file_text "$TEMPLATE_ROOT/$src"
  RENDERED="$FILE_TEXT"
  check_residual "$dest"
  add_file "$dest" "$HASH_MARKER"$'\n'"$RENDERED"
}

enqueue_git_context() {
  local src="$1" dest="$2" first rest
  [ -f "$TEMPLATE_ROOT/$src" ] || die "缺少模板源文件: $src"
  read_file_text "$TEMPLATE_ROOT/$src"
  RENDERED="$FILE_TEXT"
  check_residual "$dest"
  if [[ "$RENDERED" == '#!'* ]]; then
    first="${RENDERED%%$'\n'*}"
    if [[ "$RENDERED" == *$'\n'* ]]; then rest="${RENDERED#*$'\n'}"; else rest=""; fi
    RENDERED="${first}"$'\n'"${HASH_MARKER}"$'\n'"${rest}"
  else
    RENDERED="${HASH_MARKER}"$'\n'"${RENDERED}"
  fi
  add_file "$dest" "$RENDERED"
}

enqueue_config() {
  local src="templates/project-config.example.yml" dest=".project-standards.yml" line trimmed raw
  [ -f "$TEMPLATE_ROOT/$src" ] || die "缺少模板源文件: $src"
  read_file_text "$TEMPLATE_ROOT/$src"
  raw=""
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    [ -z "$trimmed" ] && continue
    case "$trimmed" in \#*) continue ;; esac
    if [ "$USE_MIGRATIONS" = 0 ]; then
      case "$trimmed" in
        migrations_dir:*|migration_checksum_table:*|migration_runner:*|db_preview_command:*) continue ;;
      esac
    fi
    raw+="$line"$'\n'
  done <<< "$FILE_TEXT"
  apply_tokens "$raw"
  check_residual "$dest"
  local header
  header="${HASH_MARKER}"$'\n'"# 项目规范配置：仅非敏感元数据与命令；验证命令只记录，不在初始化阶段执行。"$'\n'
  add_file "$dest" "${header}${RENDERED}"
}

# 根入口与模板渲染文件。
enqueue_render_md "templates/AGENTS.md" "AGENTS.md"
enqueue_render_md "CLAUDE.md" "CLAUDE.md"
enqueue_render_md "GEMINI.md" "GEMINI.md"
enqueue_render_md "CODEX.md" "CODEX.md"
enqueue_render_md "OPENCODE.md" "OPENCODE.md"
enqueue_render_md "templates/CONTRIBUTING.md" "CONTRIBUTING.md"
enqueue_render_md "templates/README.md" "README.md"
enqueue_config
enqueue_hash_file ".editorconfig" ".editorconfig"
enqueue_hash_file ".gitattributes" ".gitattributes"
enqueue_hash_file ".gitignore" ".gitignore"

enqueue_render_md "docs/standards/README.md" "$DOCS_ROOT/standards/README.md"
enqueue_render_md "docs/standards/workspace.md" "$DOCS_ROOT/standards/workspace.md"
enqueue_render_md "docs/standards/git-workflow.md" "$DOCS_ROOT/standards/git-workflow.md"
enqueue_render_md "docs/standards/verification.md" "$DOCS_ROOT/standards/verification.md"
enqueue_render_md "docs/standards/configuration-release.md" "$DOCS_ROOT/standards/configuration-release.md"
enqueue_render_md "docs/standards/external-integrations.md" "$DOCS_ROOT/standards/external-integrations.md"
if [ "$USE_MIGRATIONS" = 1 ]; then
  enqueue_render_md "docs/standards/migration-immutability.md" "$DOCS_ROOT/standards/migration-immutability.md"
fi
enqueue_render_md "docs/versions/README.md" "$DOCS_ROOT/versions/README.md"
enqueue_render_md "docs/versions/_template.md" "$DOCS_ROOT/versions/_template.md"

enqueue_render_md ".agents/skills/git-commit/SKILL.md" ".agents/skills/git-commit/SKILL.md" 1
enqueue_render_md ".agents/skills/git-commit/references/branch-and-docs-rules.md" ".agents/skills/git-commit/references/branch-and-docs-rules.md"
enqueue_render_md ".agents/skills/git-commit/references/commit-message-template.md" ".agents/skills/git-commit/references/commit-message-template.md"
enqueue_render_md ".agents/skills/git-commit/references/project-detection.md" ".agents/skills/git-commit/references/project-detection.md"
enqueue_git_context ".agents/skills/git-commit/scripts/git-context" ".agents/skills/git-commit/scripts/git-context"

# 预检目标目录：分类为创建/更新/未变更/冲突。冲突文件在任何写入前一次性报告。
CREATE_LIST=(); OVERWRITE_LIST=(); UNCHANGED_LIST=(); CONFLICT_LIST=()
for dest in "${FILE_ORDER[@]}"; do
  abs="$TARGET_DIR/$dest"
  if [ -f "$abs" ]; then
    read_file_text "$abs"
    if [ "$FILE_TEXT" = "${NEW_CONTENT[$dest]}" ]; then
      UNCHANGED_LIST+=("$dest")
    elif [[ "$FILE_TEXT" == *"$MARKER_TEXT"* ]]; then
      if [ "$FORCE" = 1 ]; then OVERWRITE_LIST+=("$dest"); else CONFLICT_LIST+=("$dest — 模板托管文件已变更，需 --force 才会更新"); fi
    else
      CONFLICT_LIST+=("$dest — 已存在且不含模板管理标记，永不覆盖")
    fi
  elif [ -e "$abs" ]; then
    CONFLICT_LIST+=("$dest — 目标路径已存在且不是普通文件")
  else
    CREATE_LIST+=("$dest")
  fi
done

info "模板仓库: $TEMPLATE_ROOT"
info "目标项目: $TARGET_DIR"
info "集成分支: $([ "$USE_INTEGRATION" = 1 ] && printf '%s' "$INTEGRATION_BRANCH" || printf '未启用（已移除相关段落）')"
info "迁移模块: $([ "$USE_MIGRATIONS" = 1 ] && printf '已启用（%s）' "$MIGRATIONS_DIR" || printf '未启用（跳过迁移规范）')"
info ""

if [ "${#CONFLICT_LIST[@]}" -gt 0 ]; then
  info "冲突（共 ${#CONFLICT_LIST[@]} 个，不会覆盖）:"
  for dest in "${CONFLICT_LIST[@]}"; do info "  CONFLICT $dest"; done
fi
if [ "${#CREATE_LIST[@]}" -gt 0 ]; then
  info "创建（${#CREATE_LIST[@]}）:"
  for dest in "${CREATE_LIST[@]}"; do info "  CREATE $dest"; done
fi
if [ "${#OVERWRITE_LIST[@]}" -gt 0 ]; then
  info "更新（--force，仅带模板管理标记的文件，共 ${#OVERWRITE_LIST[@]}）:"
  for dest in "${OVERWRITE_LIST[@]}"; do info "  OVERWRITE $dest"; done
fi
if [ "${#UNCHANGED_LIST[@]}" -gt 0 ]; then
  info "未变更（跳过，共 ${#UNCHANGED_LIST[@]}）:"
  for dest in "${UNCHANGED_LIST[@]}"; do info "  UNCHANGED $dest"; done
fi
info ""

for dest in "${CREATE_LIST[@]}" "${OVERWRITE_LIST[@]}"; do
  abs="$TARGET_DIR/$dest"
  mkdir -p -- "$(dirname -- "$abs")" || die "无法创建目录: $(dirname -- "$abs")"
  printf '%s' "${NEW_CONTENT[$dest]}" > "$abs" || die "写入失败: $abs"
  if [ "$dest" = ".agents/skills/git-commit/scripts/git-context" ]; then
    chmod +x -- "$abs" 2>/dev/null || true
  fi
done

info "下一步（本脚本未执行，请确认授权后手动运行）:"
info "  git -C \"$TARGET_DIR\" diff --check"
info "  pwsh -NoProfile -File \"$TEMPLATE_ROOT/scripts/verify-template.ps1\" -TargetPath \"$TARGET_DIR\""
info "  bash \"$TEMPLATE_ROOT/scripts/verify-template.sh\" --target \"$TARGET_DIR\""

if [ "${#CONFLICT_LIST[@]}" -gt 0 ]; then
  info ""
  info "初始化完成但存在 ${#CONFLICT_LIST[@]} 个冲突未覆盖；解决冲突后可重复运行本脚本（幂等）。"
  exit 2
fi
info ""
info "初始化完成。"
exit 0
