# Usage Lens

A private, native SwiftUI macOS app that shows how much you use **Codex** and **Claude Code**: tokens, sessions, models, projects and an API-equivalent cost estimate. Everything is computed on your Mac from the history files those tools already keep. There is no account, no analytics and no server.

![Overview using demo data](docs/overview.png)

*Screenshot uses generated demo data.*

## Features

- **Overview, Insights, Models and Projects** views with source, period and category filters.
- **Search and navigation.** Search projects, models, effort and saved rates; collapse the sidebar to make more room.
- **Work and Personal categories.** Choose a default on first launch, then move individual projects to Personal. Reports and CSV export can be split or filtered by category.
- **Project suggestions.** Review folder-based suggestions individually or accept selected suggestions together. Nothing changes until you approve it.
- **API-equivalent estimates** from default or custom rates. They are comparisons, not invoices.
- **Default model rates** are included and can be refreshed from the providers' public pricing pages on request. Custom rates are never overwritten.
- **Light, dark or automatic** appearance.
- **Desktop widgets** for an overview, today's usage, cache reads, top models and the Work/Personal split on macOS 14 or later.
- **Private by design.** See [PRIVACY.md](PRIVACY.md).

## Install

Download the DMG for your Mac from the [latest release](../../releases/latest) (Apple Silicon or Intel), open it, and drag **Usage Lens** to Applications. Compare the file's SHA-256 with `SHA256SUMS-DMG.txt` on the release page:

```sh
shasum -a 256 Usage-Lens-macOS-arm64.dmg
```

The current DMG downloads and the apps inside are signed by AFIRINGE and notarized by Apple. See [signing setup](NOTARIZATION.md) for release details.

Requires macOS 12 or later.

### Desktop widgets

On macOS 14 or later, open Usage Lens and let its first scan finish. Open the macOS widget gallery, search for Usage Lens, and add a widget to your desktop or Notification Center. Widgets show a locally shared summary and its last refresh time. The app scans while it is open; when it is closed the widgets show the last saved summary, and macOS decides when to refresh them.

## Build from source

Install Xcode (the full app) and a current stable [Rust](https://rustup.rs) toolchain, then:

```sh
cargo test --locked
./build-app.sh
open "dist/Usage Lens.app"
```

The default source build is ad-hoc signed for local development. Widgets need a consistently signed app and extension with the same valid macOS app-group entitlement; ad-hoc builds may not be able to share the widget summary. For a different signing team, set `USAGE_LENS_APP_GROUP` to that team's app-group identifier for both building and signing.

To try the app without any real history, run it with demo data:

```sh
"dist/Usage Lens.app/Contents/MacOS/usage-lens-mac" --demo
```

## What it reads

Only `.jsonl` history files under `~/.codex/sessions`, `~/.codex/archived_sessions` and `~/.claude/projects`. It stores counters and metadata (not prompts or responses) in `~/Library/Application Support/Usage Lens Mac/`, plus your rates and category choices. Project names are the last folder name recorded in the history.

Suggestions use broad folder clues from recorded working-directory metadata and categories you explicitly assigned to the same project name in the other source. They are local, require no model calls, and are not proof of what a task was for. Conflicting or unclear clues are left for manual review; full folder paths are not stored for suggestions.

## How the numbers work

- A *usage record* is one accounting event (Codex) or one distinct response (Claude); a Claude response is not necessarily a user turn.
- Claude snapshots with the same session, response and request IDs are deduplicated, keeping the most complete snapshot. Zero-token records are omitted.
- For Codex, cache reads and writes are subtracted from the reported input total to give uncached input. Structured per-response usage takes precedence over cumulative snapshots; conflicting turns are flagged.
- Reasoning tokens are shown separately and are not added to output again.
- Time filters are rolling periods from now; rows without timestamps appear only in All time.
- Only history files that still exist can be read.
- Default prices are current API-equivalent estimates applied to all history, not historical invoices or subscription charges. They use standard short-context rates, 30-minute OpenAI cache writes, and 5-minute Claude cache writes. Long context, fast tiers, longer cache retention, and regional pricing can differ. Unverified models stay unpriced.

## Updates and feedback

Choose **Usage Lens → Check for Updates…** in the macOS menu bar, or open **About & updates**. Updates download and install inside the app after you choose to install them. The signed feed and update archive are verified before installation. Automatic checks are off by default and can be enabled in **About & updates**. Checks contact GitHub but do not send usage data. Versions before this updater was added need a one-time manual installation of a newer release.

On **Rates**, *Update default rates* requests a fixed list of public provider pricing pages, without sending your usage. *Send feedback* opens a pre-filled GitHub issue in your browser. Please do not paste prompts, code or private project names into issues.

## Uninstall

Quit the app and move it to the Trash. To remove its data as well, delete `~/Library/Application Support/Usage Lens Mac/` and the local shared widget container `~/Library/Group Containers/3DU8NHP73Z.io.github.ahmedhussainmv.usage-lens/`. Your Codex and Claude history files are never modified.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Releases are described in [RELEASING.md](RELEASING.md).

## License

[MIT](LICENSE). Usage Lens is an independent project and is not affiliated with or endorsed by OpenAI or Anthropic; Codex and Claude are trademarks of their respective owners.
