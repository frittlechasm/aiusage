<div align="center">

# aiusage

[![License](https://img.shields.io/badge/license-MIT-111111?style=flat-square)](./LICENSE)
[![GitHub](https://img.shields.io/badge/github-frittlechasm%2Faiusage-111111?style=flat-square&logo=github)](https://github.com/frittlechasm/aiusage)

<img src="./img.png" alt="aiusage CLI output" width="1000" />

_AI subscription usage in your terminal._

</div>

## Install

macOS, Linux, WSL:

```bash
curl -q -fsSL https://raw.githubusercontent.com/frittlechasm/aiusage/main/install.sh | sh
```

Windows PowerShell:

```powershell
irm https://raw.githubusercontent.com/frittlechasm/aiusage/main/install.ps1 | iex
```

- Requires `bash`, `curl`, `jq`.
- Grok Build's optional automatic browser-cookie lookup also requires `sqlite3`.
- Chromium-based browsers additionally require `python3`; Linux also requires `openssl`.
  macOS uses its built-in CommonCrypto API for decryption, keeping the browser key out of process arguments.
- Set `CURSOR_COOKIE` to skip browser lookup and these optional dependencies.

By default this installs to `~/.local/bin` on macOS/Linux/WSL and `%LOCALAPPDATA%\Programs\aiusage\bin` on Windows. To choose a directory:

```bash
curl -q -fsSL https://raw.githubusercontent.com/frittlechasm/aiusage/main/install.sh | sh -s -- --dir "$HOME/bin"
```

For an install from a checkout without editing your shell profile, run `sh install.sh --source ./aiusage --no-path-update`.

## Usage

Use `aiusage` on `PATH` after installation or `./aiusage` from the repository root.

```bash
./aiusage                         # auto-detect providers
./aiusage claude                  # Claude only
./aiusage cursor claude           # Grok Build + Claude
./aiusage grok                    # Grok Build TUI only
./aiusage codex antigravity       # any subset, in the order you want
./aiusage opencode-go             # OpenCode Go only
./aiusage --version               # print the installed version
./aiusage update                  # update to the latest GitHub release
```

With no arguments or `all`, the CLI checks detected providers. Named requests skip duplicate names.
Unavailable named providers are reported on stderr. If none are available, the command exits with status 1.
A zero exit status can still include individual provider errors.

Redirected output omits the loading animation and ANSI colors. Set `NO_COLOR=1` to disable terminal colors.

`aiusage update` checks the latest GitHub release, validates the downloaded script, and atomically replaces the installed script. The install directory must
be writable by the current user.

## How it works

- Runs as one Bash script with no build step.
- Reads quota reports or local quota files, or calls provider usage endpoints with existing credentials.
- On macOS, Claude credentials are read from Keychain first, falling back to `~/.claude/.credentials.json` when no token can be read. Linux uses the
credentials file.
- Local sources include `~/.codex/auth.json`, `~/.gemini/oauth_creds.json`, `~/.local/share/opencode/auth.json`, `~/.grok/auth.json`, Claude credentials,
browser cookies for Grok Build, and JetBrains quota files.
- If auth is missing, expired, or the upstream endpoint changed, that provider is shown as unavailable or returns an error line.

## Provider notes

| Provider | What it shows | Auth source |
|----------|--------------|-------------|
| Claude | `5h`, `Weekly`, and optional `Fable` usage bars, banked reset count and expiries when offered, extra credit usage | `claude` login credentials |
| Codex | Available usage windows (for example `5h` or `Weekly`), banked reset expiries, and extra credits | `~/.codex/auth.json` |
| Grok Build (`cursor`, formerly Cursor) | Legacy monthly credit or request usage | Browser cookies or `CURSOR_COOKIE` |
| Antigravity | Usage and reset times for each model group and quota window | `agy` login |
| Gemini (deprecated) | Legacy Code Assist quota usage | `gemini` login credentials |
| JetBrains | AI credit usage from local IDE quota state | `AIAssistantQuotaManager2.xml` |
| Copilot | AI Credits usage, with legacy `Premium`, `Chat`, and `Completions` quotas when applicable | `COPILOT_GITHUB_TOKEN` or `copilot login` |
| OpenCode Go | `5h`, `Weekly`, and `Monthly` usage | `opencode` login credentials, `OPENCODE_GO_API_KEY`, or `OPENCODE_API_KEY` |
| Grok Build TUI (`grok`) | Weekly credit usage | `grok login` session in `~/.grok/auth.json` (or `$GROK_HOME`) |

- Claude limit resets can be redeemed in **Settings → Usage** on Claude web or Desktop; the CLI shows the remaining count and available expiry dates.
- `aiusage cursor` can find a Grok Build session in Firefox, Chrome, Arc, Brave, Edge, or Helium.
- Legacy Grok Build plans have monthly pools. The X Subscription shares a weekly pool across Grok Build and other Grok apps.
  [Grok Build usage and limits](https://docs.grok.com/build/agents-window/help/models-and-usage/usage-limits)
- Antigravity uses the optional `agy` CLI, version 1.1.11 or later. Sign in with `agy` and leave slash commands enabled.
  If `agy` is installed and signed out, the quota check can take up to 15 seconds.
  [Antigravity CLI changelog](https://antigravity.google/docs/changelog)
- Google moved individual, AI Pro, and AI Ultra users to Antigravity on June 18, 2026.
  For existing Code Assist licenses, use `aiusage gemini` or `aiusage all gemini` to include the deprecated provider.
  [Google's migration announcement](https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)
- Copilot uses AI Credits for current plans and retains premium-request tracking for legacy annual plans.
- Copilot plans with unlimited or org-managed quotas may show only the plan name instead of bars.
- The Grok Build TUI session lasts about 6 hours and refreshes only while `grok` runs. After an idle period, run `grok` once to refresh it.
  `XAI_API_KEY` cannot read subscription usage.
- Provider endpoints and response shapes can change over time.

## Adding providers

1. Verify the quota source and add `fetch_<provider>()` with logged-out, expired-session, and network-error handling as applicable.
2. Register the provider in `provider_label()`, `provider_fetch_fn()`, `provider_available()`, and `provider_unavailable_message()`.
   Add its identifier to `AUTO_PROVIDERS` for automatic discovery.
3. Add cases in `tests/integration/providers/test_<provider>.bash` and update the provider notes above.
   Use `tests/helpers/mock_setup.bash` for HTTP mocks.
   Give each provider its own temporary files. The Antigravity timeout tests run alongside the other providers.

## Testing

Run the full suite with `./tests/run_tests` after every change.
Unit and integration tests run concurrently. Keep their fixtures isolated. The runner prints unit results first.
While editing, you can run one file by passing its exact path relative to `tests/`.

```bash
./tests/run_tests unit/test_rendering.bash
./tests/run_tests integration/providers/test_codex.bash  # Codex only
./tests/run_tests integration/test_providers.bash        # All providers
```

- `tests/unit/` covers helpers and pure functions (calculations, rendering, formatting, caching, CLI args).
- `tests/integration/` covers `fetch_*` provider functions.

> [!WARNING]
> **Security**
>
> Treat this as a local utility with access to existing auth state.
>
> - This script reads local auth files, local quota files, and browser cookie stores for Grok Build. Run it only on machines you trust.
> - On macOS, extracted Grok Build and Copilot credentials are cached in the login Keychain through `security` commands on stdin.
>   Normal Keychain approval rules still apply. Oversized or multiline values skip this optional cache.
>   On Linux, they are cached in `~/.cache/aiusage/` with `0600` permissions.
> - If you set `CURSOR_COOKIE`, `COPILOT_GITHUB_TOKEN`, `OPENCODE_GO_API_KEY`, or `OPENCODE_API_KEY` manually, avoid leaving them in shell history or dotfiles.
> - Requests pass headers and bodies through curl configuration on stdin. Credentials stay out of process arguments and config files.
> - Provider requests, installer downloads, and self-updates ignore default curl configuration files such as `.curlrc`.
> - Install-directory paths are written to shell profiles as literal values. Control characters are rejected.
> - Do not commit token files, copied cookies, or cache files.
> - Because this is a plain Bash script, you can audit exactly what it reads and what URLs it calls before running it.

---

<sub>Inspired by [codexbar](https://github.com/steipete/codexbar) by [@steipete](https://github.com/steipete).</sub>
