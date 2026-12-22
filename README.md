# profile

Cross-platform shell profiles for PowerShell, bash, zsh, and fish with consistent keybindings, a git-aware prompt, and self-updating installs.

## Profiles

| File | Shell |
|---|---|
| `profiles/DollarSignPROFILE.ps1` | PowerShell (pwsh + Windows PowerShell) |
| `profiles/dotbashrc` | bash |
| `profiles/dotzshrc` | zsh |
| `profiles/configdotfish` | fish |

## Quick Start

### PowerShell

```powershell
iwr profile.jakehildreth.com | iex
```

### bash / zsh / fish

```bash
curl profile.jakehildreth.com | $SHELL
```

The installer detects your shell automatically, backs up your existing `$PROFILE`/`.zshrc`/`.bashrc`/`~/.config/fish/config.fish` file with a timestamp, writes the new profile, and reloads your shell.

On each subsequent interactive terminal session, the profile loads and checks for updates.

## Features

### Keybindings

Consistent across all four shells on Windows and macOS:

| Chord | Action |
|---|---|
| `Ctrl+U` | Clear to start of line |
| `Escape` | Revert/clear line |
| `Alt+Left` / `Ctrl+Left` | Backward word |
| `Alt+Right` / `Ctrl+Right` | Forward word |
| `Alt+Backspace` / `Ctrl+Backspace` | Delete word backward |
| `Ctrl+Delete` / `Alt+Delete` | Delete word forward |

### Prompt

Displays terminal dimensions, current path, git branch, and shell name.

```
[100x35] ~/dev/profile [main]
fish>
```

### Functions

- `New-Credential` / `new_credential` — interactive credential prompt, cross-platform
- `Get-IPAddress` / `get_ip_address` — lists non-loopback IPv4 addresses
- `Install-AgentContent` / `gai` — installs global user-level agent content: fetches instructions, agents, skills, and Copilot CLI hooks from upstream into `~/.agents/` and copies them into each agent harness directory that already exists (`~/.claude`, `~/.omp/agent`, `~/.copilot`). It maintains a canonical `~/AGENTS.md` with conditional instruction references and links the OMP and Copilot user instruction files to it. Copilot instructions retain their file-type `applyTo` scopes. Each source is applied independently; changed files are backed up as `*.bak.<timestamp>`. Needs `curl` and `jq` in bash/zsh/fish.
- `New-Function` — scaffolds a new PowerShell function file with comment-based help

### Detailed agent-content updates and run logs

PowerShell's normal `gai` update remains concise. Use common `-Verbose` to show each unified diff before its write and print the run-log path:

```powershell
gai -Verbose
```

Every normal write run appends changed-file diffs, backups, source outcomes, errors, and run metadata to one continuous `gai.log`. Unchanged files are omitted. Logs are retained until you delete them manually. The log is private to the current user and is stored at:

- macOS/Linux: `$XDG_STATE_HOME/gai/gai.log` when `XDG_STATE_HOME` is a non-empty absolute path; otherwise `~/.local/state/gai/gai.log`
- Windows: `$env:LOCALAPPDATA\gai\gai.log` when `LOCALAPPDATA` is a non-empty absolute path; otherwise `~\AppData\Local\gai\gai.log`

Print an existing log path without downloading or updating content:

```powershell
gai -LogPath
```

The command fails if the log does not exist and never creates the state directory. Use the path with native file, search, selection, and diff tools to inspect and compare runs.

**Sensitive content:** verbose output and run logs can contain old and new file content. Review this exposure before enabling detailed output or sharing a log. Binary content and text diffs larger than 64 KiB are omitted.

PowerShell `gai -WhatIf` remains a non-mutating dry run outside temporary staging. It does not create or change destination content, backups, or the run log.

### Auto-Update

On each interactive session, the profile fetches the latest version. Behavior is controlled by an optional header line in your rc file:

```
# AutoUpdate=never   # skip all updates silently
# AutoUpdate=always  # always update without prompting
```

When an update is available and no preference is set, you are prompted with a diff view and four options: update always, update once, skip once, or skip forever.

## Installers

| File | Description |
|---|---|
| `installers/install.sh` | bash/zsh/fish installer (curl-pipeable) |
| `installers/Install-DollarSignPROFILE.ps1` | PowerShell installer (iwr-pipeable) |

Both installers:
- create a timestamped backup before any write
- respect existing `AutoUpdate` preferences
- show a color-coded diff on request
- reload the shell after a successful install

## License

MIT License - see [LICENSE](LICENSE) file for details.

---

Made with 💜 by [Jake Hildreth](https://jakehildreth.com)
