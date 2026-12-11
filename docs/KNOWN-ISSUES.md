# Known issues (iris-agentic-dev 1.7.x on Windows) and how the kit handles them

| # | Issue | Kit workaround |
|---|---|---|
| 1 | iad cannot parse VS Code `settings.json` when it contains comments (JSONC), so Server Manager auto-discovery fails | `setup` writes a strict-JSON copy of `intersystems.servers` (no password) to `~/.config/Cursor/User/settings.json`, and registers the server in `%APPDATA%\iris-agentic-dev\servers.json` with `"credential": "server-manager"`. The password is read from VS Code Server Manager storage. |
| 2 | With that setup there is no default connection | Every tool call must pass `"server": "<Server.Name>"` |
| 3 | `skill install` writes Claude Code skills to `%APPDATA%\Claude\skills`, which Claude Code does not read | The kit moves them to `~/.claude/skills/<name>/` |
| 4 | `skill install --force` (in the upstream README) does not exist in the CLI | Not used |
| 5 | Upstream README examples use stale parameter names | `iris_query` takes `query` (not `sql`); `iris_search` needs a `documents` scope such as `["MyPkg.*.cls"]` and `limit`. Check with `iris-agentic-dev tool <name> --schema` |
| 6 | IRIS older than 2023.1 (e.g. 2022.1) is below the official requirement | Mostly works. Known failures: `resolve_dynamic_dispatch` (uses `FETCH FIRST`), `iris_info` what=`modified`/`jobs`/`csp_apps` (404/405). Use `iris_query` instead |
| 7 | If `/api/atelier` allows unauthenticated access (typical of a "Minimal security" install), every call runs as `UnknownUser` whatever password is sent | `status.cmd` / `setup` show a warning. Fix: run **`secure-atelier.cmd`** (checks the Server Manager password first, sets password-only, verifies the login, restores the old setting if the login fails), or do it by hand (below) |
| 8 | PowerShell 5.1 mangles native-command arguments that contain JSON with spaces | The kit builds the command line itself (`ProcessStartInfo`) |
| 9 | Files written under `%APPDATA%` from inside the Claude desktop app are private to the app | Run `setup.cmd` from Explorer or your own terminal, not from inside an agent |

## #7: make /api/atelier require a password

Do this only on your own development instance, and only if your IRIS account (the one in VS Code
Server Manager) has a saved password: VS Code and iad will then log in with it.

**Management Portal**: System Administration > Security > Applications > Web Applications >
`/api/atelier` > Allowed Authentication Methods: tick **Password** only (untick Unauthenticated) > Save.

**Or in an IRIS terminal** (namespace `%SYS`):

```objectscript
Set p("AutheEnabled")=32 Write ##class(Security.Applications).Modify("/api/atelier",.p)
```

To undo: the same with `64` (unauthenticated only) or `96` (both). Then run `status.cmd`:
`IRIS connection` should show your own user.

## Do not install (yet)

- The upstream Claude Code **plugin** (`/plugin install iris-dev`): its compile-on-save hooks write to IRIS on every save
- `skill install --all` by default: upstream advises loading skills narrowly (agent brief). The upstream README says the skills'
  effect is **not measured yet, in either direction** (its graded run found no difference). The only negative figure is
  `objectscript-loop-patterns` at −19% when loaded for all tasks, from an older model-judged benchmark the README says not
  to read as current. So the kit installs 4 skills that fit this work; adding others in `config\settings.json` is fine.
- Write tiers (compile/execute/test) before a least-privilege IRIS service account exists
