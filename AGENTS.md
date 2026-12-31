# Meridian 并行开发

> **这里经常有多个对话、多个 Agent 同时开发。每个任务独占一个分支和 worktree。禁止在主仓 `main` 混改，禁止中途切换主仓分支。**

`main` 是唯一长期分支，必须始终可构建、能通过完整验证、随时可装机。**默认只做快速验证。合入代码不发包，不重签，不装机。**

## 开工

在干净的主仓 `main` 执行。每个功能、修复或维护任务选一个唯一短名，分支用 `feat/<短名>`、`fix/<短名>`、`refactor/<短名>` 或 `chore/<短名>`。

```zsh
git pull --ff-only origin main &&
git worktree add -b fix/cli-link ~/AGI/meridian-wt/cli-link main &&
cd ~/AGI/meridian-wt/cli-link
```

只在自己的 `~/AGI/meridian-wt/<短名>` 修改、暂存和提交。按逻辑步骤提交，格式为 `<type>(<scope>): <一句话结果>`，例如 `fix(cli): 让命令跟随正式装机包`。

**`niushuanan/meridian` 是公开仓库（Public）。** 提交前核对作者邮箱和 `git diff --cached`。严禁提交密钥、Token、账号资料、本机私有日志、临时验收截图或半成品 WIP。

## 日常开发与合入（默认）

在自己的 worktree 运行快速验证。它检查源码、编译 Swift 目标、运行核心单测和隔离 CLI 测试，无需 `dist`。worktree 和非 `main` 分支禁止发包、覆盖正式 App、改动 `~/.local/bin/meridian` 软链或两端 Skill。

```zsh
zsh -f Tests/run.zsh --fast
```

一次只合一个需求。回主仓更新 `main`，若主干有变化，先在任务 worktree 同步并重跑 `--fast`。确认两边工作区干净、验证通过且获准交付后，在主仓执行。每个需求保留独立合并提交，方便整体回滚。

```zsh
git merge --no-ff fix/cli-link -m 'fix(cli): 让命令跟随正式装机包' &&
git push origin main &&
git worktree remove ~/AGI/meridian-wt/cli-link && git branch -d fix/cli-link
```

直推成功后立即清理对应 worktree 和本地短分支。版本里程碑在 `main` 打语义化 Tag，例如 `v8.0.0`。

## 按需发版与装机

只在准备升级本机运行版、改动涉及打包、图标、Skill 或 `Info.plist`，或用户明确要求发版装机时，在干净的主仓 `main` 做一次完整构建和验证。

```zsh
zsh -f Packaging/build.zsh &&
zsh -f Tests/run.zsh
```

`build.zsh` 优先使用非空的 `MERIDIAN_SIGN_IDENTITY`，其次用钥匙串里的 `Meridian Local Signing`，都没有时回退到 ad-hoc。沿用同一证书有助于保留 macOS 授权。首次切换证书或用 ad-hoc 覆盖安装后，可能需要重新授权辅助功能。

验证通过且确需装机时，单独运行 `zsh -f Packaging/install-cli.zsh`。否则保留已授权的 App。

装机只保留 `~/Applications/Meridian <VERSION>/Meridian.app`，版本取自 [App.plist](Packaging/App.plist) 随包写入的 `CFBundleShortVersionString`。日常 CLI 和两端 Skill 均由正式包提供。

## 工程约束

以 [Tests/run.zsh](Tests/run.zsh) 的实际门禁为准，构建、验签和隔离测试见 [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md#构建和复验)。每个 `.swift`、`.py`、`.zsh`、`.mjs` 文件最多 350 行，部分模块更严。只比较字段或内容，禁止哈希比较。不用 Docker，不引入第三方 Swift 包。使用 macOS 原生工具，脚本按当前构建并发自动调档（独享最高 6 线程、检测到其他 Swift 构建自动降为 2 线程，可用 `MERIDIAN_JOBS` 覆写），并跨 worktree 共享主仓 `.build/module-cache`。16 GB 机器上多任务合计同时只跑 1–2 个构建。
