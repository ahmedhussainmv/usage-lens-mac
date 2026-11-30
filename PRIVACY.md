# Privacy

Usage Lens is local-first.

**Read:** `.jsonl` history files under `~/.codex/sessions`, `~/.codex/archived_sessions` and `~/.claude/projects`. They may contain private conversation text; the app does not store it.

**Stored locally** in `~/Library/Application Support/Usage Lens Mac/usage.sqlite` (private permissions): token counters, model and effort names, hashed session identifiers, project folder names, parsing cursors, broad folder-category clues, your rates, your Work/Personal choices and a few settings. Suggestions do not store full folder paths. No prompts, responses, file contents or API credentials are stored.

**Widgets:** A private local app-group file holds aggregate token totals, daily counts, category totals, the top model and project names, and its refresh time. It contains no prompts, responses, thread IDs or file paths. The widget reads that file locally; no data is uploaded. Project names may be visible on your desktop if you choose a large overview widget.

**Network:** An update check runs only when you start it or opt in. It contacts GitHub for a signed feed and, if you choose to install an update, downloads the signed app archive. GitHub receives normal connection information such as your IP address; the feed URL identifies the app and Mac architecture. On the Rates page, **Update default rates** fetches public pricing pages from OpenAI and Anthropic only when you select it. The rate refresh requests a fixed list of public model IDs, not your model history; neither feature sends usage data, project names, prompts, or responses. There is no analytics, crash reporting or account.

**Feedback** opens a pre-filled GitHub issue in your browser containing the app and macOS versions. Nothing is sent until you submit it, and you can edit it first.

**Export CSV** writes a file only where you choose. It contains project folder names and token counts.

**Demo mode** (`--demo`) uses generated data in a temporary folder and reads nothing from your Mac.
