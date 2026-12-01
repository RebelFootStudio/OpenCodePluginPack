# OpenCode plugin pack

Download the release zip from this repository's Releases page:

https://github.com/RebelFootStudio/OpenCodePluginPack/releases/latest

The direct asset for v1.0.1 is:

https://github.com/RebelFootStudio/OpenCodePluginPack/releases/download/v1.0.1/OpenCodePluginPack.zip

You can also use Code > Download ZIP on the repository. That archive has `install.ps1` at the root (plus workflow files you can ignore). Vendor plugin archives are stored in the repository as `.tgz.b64` files; `install.ps1` decodes them automatically. The release zip already contains the decoded `.tgz` files.

A local install pack for OpenCode 2.x on Windows 11. It installs into your user folder only. It does not need admin rights. It never creates or writes `cli.json`.

Researched on 30 Nov 2026 from the official OpenCode plugin docs, the awesome-opencode list, npm, and GitHub.

## Install

1. Close OpenCode completely.
2. Unzip this pack to any folder you can write, for example `%USERPROFILE%\Downloads\opencode-plugin-pack`.
3. Open Windows PowerShell 5.1 (no admin) in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

If Windows blocked the zip, unblock the script first:

```powershell
Unblock-File .\install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

4. Start OpenCode. In default (online) mode, OpenCode may download the pinned npm packages into its user cache on first start. Use offline mode if npm is blocked:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Offline
```

Optional flags: `-DryRun`, `-SkipMemory`, `-SkipGit`, `-SkipCost`, `-IncludeLocalTokens`, `-ConfigDir "D:\path\to\opencode"`.

## What the script does

- Writes only under `%USERPROFILE%\.config\opencode` (or `%XDG_CONFIG_HOME%\opencode` if that variable is set).
- Backs up `opencode.json` or `opencode.jsonc` by renaming it to `opencode.json.bak-YYYYMMDD-HHMMSS` before any change. It never deletes files.
- Merges plugin entries into the existing config. Other keys are left as they are. If the file had comments (JSONC), the rewritten file is plain JSON; the renamed backup still has the original comments.
- Does not create, backup, or write `cli.json`. Theme and cursor settings in that file stay untouched.
- Does not run `opencode plugin add`, because that command can register TUI-only plugins in `cli.json`.

## Plugins in this pack

### 1. Memory: Operator Memory V2 (`@aerovato/operator-opencode-v2@2.5.0`)

- Repo: https://github.com/aerovato/operator-memory
- npm: https://www.npmjs.com/package/@aerovato/operator-opencode-v2
- License: BSD-3-Clause
- Why: Durable memory stored as ordinary Markdown on your machine. No cloud service, no vector database, no embeddings. Official OpenCode 2 adapter, updated 25 Nov 2026.

After the first start, in a new OpenCode session run `/operator:user-init` once. In each project run `/operator:project-init`. Memory lives in `~/.operator/user/`, `.operator/`, and `.operator-shared/`.

### 2. Git: Git Panel (`opencode-git-plugin@0.3.0`)

- Repo: https://github.com/aktug/opencode-git-plugin
- npm: https://www.npmjs.com/package/opencode-git-plugin
- License: MIT
- Why: OpenCode 2.x TUI sidebar for working-tree changes, diffs, stage/unstage, and commit. Runs Git only through OpenCode's local shell. Requires OpenCode 2.x.

This plugin is TUI-only. Upstream setup writes `cli.json`. This pack instead copies the plugin into `~\.config\opencode\plugins\opencode-git-plugin` so OpenCode can discover it without touching `cli.json`.

In a git repo, press Leader+G (or use the command palette: "Git Panel: Focus List"). Arrow keys move, Enter opens the diff, right/left stage and unstage, `c` commits, Esc exits.

### 3. Token usage: Cost dashboard (`@lidtop/opencode-cost@0.5.0`)

- Repo: https://github.com/ZackarySantana/opcode
- npm: https://www.npmjs.com/package/@lidtop/opencode-cost
- License: MIT
- Why: Current `/cost` dashboard from the Opcode monorepo (the older `opencode-cost` package is archived). Local SQLite ledger, tokens and provider-reported cost, no prompts stored. Requires OpenCode 2.2.0 or newer in the 2.x line.

After install, run `/cost`.

If the installer can see an OpenCode version older than 2.2.0, it skips this package and adds `@nandoblanco/opencode-local-tokens@0.1.3` instead (`/tokens`, `/handoff`). You can also force that with `-IncludeLocalTokens`. Repo: https://github.com/nandoblanco/opencode-local-tokens (MIT, 27 Nov 2026).

### 4. Thinking level: built-in OpenCode toggle (no plugin)

OpenCode 2.x already lets you switch how much the model thinks:

- `Ctrl+T` cycles reasoning variants on the current model (`variant_cycle`).
- `/models` can select a variant such as `provider/model#low`, `#medium`, or `#high`.

No extra plugin is installed for this. See "Gaps" below for plugins that were considered and left out.

## Gaps and options not installed

- **opencode-mem** (https://github.com/tickernelz/opencode-mem, MIT, very active): local vector memory. Heavier than Operator Memory (embedded database and embeddings). Prefer this only if you want automatic recall instead of Markdown files.
- **opencode-supermemory** and **Mem0**: need a hosted or vendor-local service. Not a good default on a locked-down work notebook.
- **oc-plugin-gitgud**: git sidebar with LLM commit messages, but last npm release was 11 Jun 2026, it targets an older plugin API, and the repo has no license file.
- **opencode-adaptive-thinking**: agent tool to set reasoning effort, but the published npm package still depends on OpenCode 1.x plugin packages.
- **opencode-gearbox**: automatic effort and model picker. Requires OpenCode 2.2.6+, can change models on its own, so it is not a default.
- **opencode-model-params**: has `/thinking-level`, but it is not on npm and has no license file.

## Safety notes

- Do not run `opencode plugin add opencode-git-plugin` if you want to keep `cli.json` unchanged.
- The script will not install into Program Files or any path outside your user config folder.
- Existing plugin entries (including other local plugins already in `plugins\`) are left in place. If `plugins\opencode-git-plugin` already exists, it is renamed to a timestamped `.bak-*` folder, not deleted.
- This pack does not publish anything and is not a GitHub release.

## Uninstall (manual)

Close OpenCode. Restore a backup by renaming the `.bak-*` file back to `opencode.json` or `opencode.jsonc`. Remove any plugin names this pack added, and rename `plugins\opencode-git-plugin` aside if you want the git panel gone. Do not delete files if you can rename them.
