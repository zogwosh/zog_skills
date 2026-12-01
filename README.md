# zog_skills

One command, run inside a project, installs the skills from this repo into that project's `.agents/skills/` and updates them the next time you run it.

在目标项目目录里执行一条命令，把本仓库的技能安装到该项目的 `.agents/skills/`，再次执行时增量更新。

## Install / 安装

Run the command in the project that should receive the skills.

在需要接收技能的项目目录中执行。

### macOS / Linux

```bash
curl -fsSL https://raw.githubusercontent.com/zogwosh/zog_skills/main/install.sh | bash
```

From a clone of this repo / 克隆本仓库后：

```bash
./install.sh
```

### Windows

```powershell
irm https://raw.githubusercontent.com/zogwosh/zog_skills/main/install.ps1 | iex
```

From a clone / 克隆后：

```powershell
.\install.ps1
```

If execution policy blocks `.\install.ps1`, run `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`.

若执行策略拦截 `.\install.ps1`，可运行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`。

## Where skills go / 安装到哪里

Each `skills/<name>/` directory is copied to `<project>/.agents/skills/<name>/`.

每个 `skills/<name>/` 会复制到 `<项目>/.agents/skills/<name>/`。

Override that directory with `--target` (PowerShell: `-Target`) or the `ZOG_SKILLS_TARGET` environment variable.

可用 `--target`（PowerShell 为 `-Target`）或环境变量 `ZOG_SKILLS_TARGET` 指定其他目录。

## Incremental updates / 增量更新

The clone is cached at `${XDG_CACHE_HOME:-~/.cache}/zog-skills` on macOS and Linux, and at `%LOCALAPPDATA%\zog-skills` on Windows. When the cache already exists, the installer runs `git pull --ff-only`, then syncs. Re-running updates skills that changed and adds skills that are new. It does not prompt.

克隆缓存在 macOS/Linux 的 `${XDG_CACHE_HOME:-~/.cache}/zog-skills`，Windows 为 `%LOCALAPPDATA%\zog-skills`。缓存已存在时执行 `git pull --ff-only`，再同步。再次运行会更新有变化的技能并加入新技能，没有交互提示。

If git is missing, the cache is not a git clone, or the fast-forward pull fails, the command exits non-zero and prints a short message on stderr.

若没有 git、缓存不是 git 仓库，或快进拉取失败，命令以非零状态退出，并在 stderr 输出一行简短说明。

## Ownership / 所有权

The installer writes `<target>/.zog-skills-manifest`, a list of the skill names it manages. It only adds, replaces, or deletes those directories.

安装器把所管理的技能名写在 `<目标>/.zog-skills-manifest` 里，并且只添加、替换或删除这些目录。

- A listed skill directory is replaced so it matches this repo, including files removed from that skill.
- A skill removed from this repo is deleted on the next run, and only that directory.
- Anything else under `.agents` is left alone. A directory that already exists and is not in the manifest is skipped, not overwritten.

- 清单中的技能目录会被替换成与本仓库一致，技能里已删除的文件也会一并去掉。
- 从本仓库删掉的技能，下次同步只删除那个目录。
- `.agents` 里的其他内容保持不动。已存在、且不在清单中的同名目录会被跳过，不会覆盖。

## Limit / 限制

The installer only fills `.agents/skills/`. It does not configure a particular agent. Harnesses that read project `.agents/skills/` (including Cursor, Codex, and Gemini CLI) can use the skills. Claude Code reads `.claude/skills/` and does not load `.agents/skills/`.

安装器只写入 `.agents/skills/`，不会为某个具体代理做额外配置。会读取项目 `.agents/skills/` 的工具（包括 Cursor、Codex、Gemini CLI）可以直接使用这些技能。Claude Code 读取的是 `.claude/skills/`，不会加载 `.agents/skills/`。
