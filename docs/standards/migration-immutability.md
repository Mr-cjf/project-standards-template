# 迁移文件不可变规范

> 可选模块：仅当项目启用数据库迁移体系并声明了 `{{MIGRATIONS_DIR}}` 时适用。项目未启用迁移模块时，本文不安装、不适用。

## 适用范围

改动 `{{MIGRATIONS_DIR}}/` 下任何文件时适用，包括只调整注释、文案、空格这类"看起来无害"的编辑。反过来，执行**批量文案替换、术语统一、注释清理**等会遍历全仓库的任务时，也必须按本规范把 `{{MIGRATIONS_DIR}}/` 显式排除。

数据库结构、数据、索引与注释的变更一律由新迁移文件承载，不在已应用迁移上就地修改。发布与回退的授权边界见[配置与发布规范](configuration-release.md)，检查项的选择见[验证与交付规范](verification.md)。

## 为什么不可变

### 校验时机与算法

项目通过 `{{MIGRATION_RUNNER}}` 执行迁移或启动应用时，会对每个已记录的迁移按文件名核对校验和（checksum）：

1. 读取迁移文件全文，去除首尾空白（trim）后计算 SHA-256；
2. 用文件名在迁移记录表 `{{MIGRATION_CHECKSUM_TABLE}}` 中查出当初应用时记录的 checksum；
3. 已应用且 checksum 不一致 → 立即报错（fail-fast），拒绝继续迁移或启动；
4. 未应用 → 普通迁移在事务中执行；被标记为不入事务的迁移（如项目约定的 `*_notx.sql` 后缀，用于并发建索引等不能入事务的语句）逐条非事务执行。

具体算法、trim 规则、记录表字段与 `_notx` 约定以项目迁移入口的实际实现为准；接入本模块时应在项目文档中写明，并与上面的通用要求保持一致。hash 只覆盖 trim 之后的内容，因此**文件末尾多余的空行不影响；文件内任何其他字节变化都会改变 hash**——注释文字、行内空格、缩进、换行符、BOM 全都算。

两点容易踩的细节：

- **BOM**：多数 trim 实现不剥离 U+FEFF。带 BOM 与不带 BOM 保存的同一内容，hash 不同。迁移文件一律保存为无 BOM 的 UTF-8。
- **换行符**：模板自带的 `.gitattributes` 已为 `*.sql` 固定 `text eol=lf`，覆盖任意目录下的迁移文件；若项目改写或移除了该规则，`core.autocrlf` 因机器而异，Windows 工作区的 CRLF 副本算出的 hash 会与通常为 LF 的构建环境不同。**本地复算前先确认文件是 LF**。

### 失败后果

- 进程 fail-fast：迁移入口或应用启动直接失败并报错退出；如果回滚/重启策略会先替换旧实例再启动新实例，失败窗口就是服务不可用时间，而不是"启动失败重试"。
- 集成测试覆盖 schema 结果，但不替代迁移入口的启动期校验；有测试通过不等于线上的 checksum 一致。
- 错误信息应同时给出记录值（`db=`）与当前文件值（`file=`），两者不等即"文件在应用后被改过"。处理方式只有两条：回滚文件到应用时的内容，或新建迁移订正（见下文）。**不得手工修改迁移记录表中的 checksum 绕过校验。**

## 三条铁律

### 一、已应用的迁移文件一个字节都不能改

包括注释文本、空行、行尾空格、换行符、BOM、文件名字母大小写。判据是"是否已在任一环境（开发 / 测试 / 预发 / 生产）应用"，不是"是否已合并到 `{{DEFAULT_BRANCH}}`"。已在测试环境应用过的文件，即使还没上生产，也视为不可变。

### 二、要订正已应用迁移的任何内容，必须新建迁移

哪怕只是把注释里的一个词换掉。注释也可能落库成为 schema 的一部分（例如列注释），所以只改注释也必须走新迁移；理由不是"改不起"，而是"改了就过不了校验"。

### 三、编号不复用、不跳号、不回填

新迁移取现有最大编号 +1。复用编号不会立刻报错（迁移以完整文件名为标识），但会让"下一个编号是几"失去依据、审计时无法按编号定位版本。历史上已经并存重复编号的，不要继续沿用这种写法，也不要把旧编号挪作他用。

## 各类改动的正确做法

| 想改什么 | 正确做法 | 关键要求 |
| --- | --- | --- |
| 列注释、表注释 | 新迁移中重新声明注释（如 `COMMENT ON COLUMN`，按项目数据库方言） | 幂等，可重复执行 |
| 加索引 | 新迁移；带 `CONCURRENTLY` 等不能入事务的语句时使用项目约定的非事务迁移（如 `_notx` 后缀） | `IF NOT EXISTS` / `IF EXISTS`，可重复执行 |
| 改数据 | 新迁移中带条件的 `UPDATE … WHERE … IS DISTINCT FROM` 或 `INSERT … ON CONFLICT` | 幂等，不覆盖人工已配置的数据 |
| 加列 | 新迁移中 `ALTER TABLE … ADD COLUMN IF NOT EXISTS` | 不写可执行的 Down / 回滚语句 |
| 已应用迁移写错了 | 回滚文件 + 新迁移重做（首选）；校验和兼容白名单兜底（有代价） | 见下 |

### 改列注释

新开一个编号的迁移重写注释即可，重复执行结果相同，天然幂等：

```sql
-- 不手写 BEGIN/COMMIT：普通迁移由迁移入口统一包事务执行
COMMENT ON COLUMN <表名>.<列名> IS '<订正后的列说明>';
```

注释里写清"为什么单开一个迁移"、原迁移为何不可改，避免下一个人再把两条路合并。

### 加索引

普通索引放 `NNN_xxx.sql`；使用并发建/删索引等不入事务的语句时必须放项目约定的非事务迁移文件（如 `NNN_xxx_notx.sql`），并遵守迁移入口对该类文件的校验规则（以项目实现为准，通用要求）：

- 非 `_notx` 文件里出现 `CONCURRENTLY` → 直接报错拒绝；
- `_notx` 文件里出现 `BEGIN` / `COMMIT` / `ROLLBACK` → 报错；
- `_notx` 文件只允许并发索引语句，混入其他 DDL/DML → 报错；
- `CREATE INDEX CONCURRENTLY` 必须带 `IF NOT EXISTS`，`DROP INDEX CONCURRENTLY` 必须带 `IF EXISTS`。

### 改数据

用 `IS DISTINCT FROM` 或 `ON CONFLICT` 保证可重跑，并显式写出不覆盖人工配置的条件：

```sql
UPDATE <配置表> AS c
SET <字段> = b.<字段>
FROM <备份或来源> AS b
WHERE c.id = b.id
  AND c.<字段> IS NULL;   -- 迁移后已被人工填写的值不会被覆盖
```

### 加列

```sql
ALTER TABLE <表名> ADD COLUMN IF NOT EXISTS <列名> <类型>;
```

不要在同一个文件里写可执行的 Down / rollback 语句——迁移入口会执行文件里的所有 SQL，不解析某些工具约定的 Up/Down 分段。

### 发现已应用迁移写错了

**首选：回滚文件 + 新迁移重做。** 把文件恢复到被应用时的内容，把订正内容写进新编号迁移：

```bash
git log --oneline -- '{{MIGRATIONS_DIR}}/NNN_xxx.sql'   # 找到应用时的提交
git checkout <commit> -- '{{MIGRATIONS_DIR}}/NNN_xxx.sql'
# 然后新建 NNN+1_xxx_fix.sql 承载订正
```

这条路不碰校验器，不需要任何环境配合，是所有场景的第一选择。

**兜底：校验和兼容白名单。** 当文件已经扩散到多个环境、内容无法或不宜回滚时，才在迁移入口的兼容规则/白名单中登记（由项目实现）。代价要认清楚：

- 校验器从此对该文件失去权威性，白名单只增不减，容易越积越多。
- 每条都要逐个环境核对真实记录值，漏一个环境就等于在那台继续失败。
- 放行是**双向**的：把文件改回旧版本也能通过，真实的 schema 漂移会被掩盖。
- 迁移入口的相关测试需要同步更新并重跑。

## 发布前自检清单

### 1. 列出本次改动涉及的迁移文件

```bash
# 上次发布点可以是 tag、commit SHA 或 origin/{{DEFAULT_BRANCH}}
git diff --name-status <上次发布点>..HEAD -- '{{MIGRATIONS_DIR}}/*.sql'
# 只看修改项
git diff --name-only --diff-filter=M <上次发布点>..HEAD -- '{{MIGRATIONS_DIR}}/*.sql'
```

- `A` = 新增 → 安全
- `M` = 修改 → **危险**，必须回滚或走白名单
- `D` / `R` = 删除或改名 → 同样危险，已应用记录会永远对不上

过滤后的输出为空才算通过。

### 2. 本地复算 checksum

先从任一已部署环境导出迁移记录（按项目实际记录表字段调整查询），保存为 `db-checksums.txt`，每行 `filename|checksum`。然后在仓库根执行（以项目迁移入口的 trim 规则为准；若实现的 trim 与 Python `str.strip()` 不同，需相应调整）：

```bash
python - <<'PY'
import hashlib, pathlib, sys

MIG = pathlib.Path("{{MIGRATIONS_DIR}}")
DB = pathlib.Path("db-checksums.txt")

db = {}
for line in DB.read_text(encoding="utf-8").splitlines():
    line = line.strip()
    if not line:
        continue
    name, checksum = line.split("|", 1)
    db[name] = checksum.strip()

bad = 0
for name, expected in sorted(db.items()):
    p = MIG / name
    if not p.exists():
        print(f"MISSING  {name}  (db recorded, local file absent)")
        bad += 1
        continue
    raw = p.read_bytes()
    # 与迁移入口一致：全文 trim 后取 sha256。BOM 不参与 trim，会算进 hash。
    actual = hashlib.sha256(raw.decode("utf-8").strip().encode("utf-8")).hexdigest()
    if actual != expected:
        hint = "  <-- local file is CRLF; verify with git show HEAD:<path>" if b"\r\n" in raw else ""
        print(f"MISMATCH {name}\n  db  ={expected}\n  file={actual}{hint}")
        bad += 1

for p in sorted(MIG.glob("*.sql")):
    if p.name not in db:
        print(f"NEW      {p.name}  (not in db = new, safe)")

print(f"\nFAILED: {bad} applied file(s) differ from db" if bad else "\nOK: all applied files match db checksums")
sys.exit(1 if bad else 0)
PY
```

用 `encoding="utf-8"`，不要用 `utf-8-sig`——后者会吞掉 BOM，算出的 hash 与迁移入口不一致。

### 3. 用隔离数据库预演

预演命令：`{{DB_PREVIEW_COMMAND}}`。

- 在隔离 / 临时数据库（本地容器、临时实例或按项目约定的沙箱库）中新建空库，按顺序应用**全部**迁移，确认普通迁移走事务、非事务迁移逐条执行；
- 新迁移单独重跑两遍，验证幂等（第二次执行无报错、无副作用）；
- 回查新迁移的结果确实落库；
- 清理临时库，不连接也不清理任何共享或生产数据库。

这一步验的是 **SQL 语义与幂等**能不能在干净库跑通，不验 hash（hash 归上一节的复算管）。

## 检查方式

| 检查项 | 方式 | 自动门禁现状 |
| --- | --- | --- |
| 是否改了已应用迁移 | `git diff --name-only --diff-filter=M <上次发布点>..HEAD -- '{{MIGRATIONS_DIR}}/*.sql'` 输出为空 | 人工执行；接入项目 CI 前不得写为自动通过 |
| checksum 是否与已部署环境一致 | 导出 `{{MIGRATION_CHECKSUM_TABLE}}` 记录后运行上面的 Python 复算片段，退出码为 0 | 人工执行 |
| 新迁移能否在干净库跑通 | 按 `{{DB_PREVIEW_COMMAND}}` 预演全量迁移 + 新迁移重跑两遍 | 人工执行 |
| 迁移入口启动期校验 | 按项目部署方式启动后确认校验通过并记录证据 | 人工确认 |

上述检查是否接入项目 CI 以项目实际配置为准；未接入自动门禁的检查由执行者人工执行，未执行的按[验证与交付规范](verification.md)记录为未验证，不得写成通过。

## 常见坑

- **"只是清理注释/统一文案"的批量任务**没有显式排除 `{{MIGRATIONS_DIR}}/`，顺手改了已应用的迁移。执行前先确认改动清单里没有该目录下的已应用文件。
- 本地复算出不一致时，先确认工作区文件是 LF 且无 BOM，再用 `git show HEAD:<path>` 取原始内容复算，区分"真的被改了"和"只是检出换行符不同"。
- 把可执行的 Down / 回滚语句写进迁移文件，迁移入口照单全收。
- 手工改写迁移记录表的 checksum 或跳过已应用记录，绕过校验只会把漂移藏到运行时。
