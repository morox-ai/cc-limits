# CLAUDE.md

Project guidance for Claude Code working in this repository.

## Project overview

cc-limits is a native macOS menu bar app written in a single Swift source file (`main.swift`). It shows Claude Code and Codex usage limits by reading the Claude Code OAuth credential from the macOS keychain and the Codex credential from `~/.codex/auth.json`, then polling each service's usage endpoint.

There is no Xcode project and no external dependency manager. The app is built directly with the system Swift toolchain.

## Important files

- `main.swift` — application source code.
- `build.sh` — compiles `main.swift` and assembles `CCLimits.app`.
- `README.md` — user-facing install and usage instructions, including the Zen mode formula.
- `ai.morox.cc-limits.plist` — LaunchAgent config for running the app at login.
- `CCLimits.app/` — generated build artifact; do not edit directly.
- `site/` — static website with no build step, deployed by `.github/workflows/pages.yml`. `PRODUCT.md` and `DESIGN.md` govern it.
- The Homebrew formula lives in `morox-ai/homebrew-tap` and builds tagged releases from source.

## Build and run

Use the repository script:

```sh
bash build.sh
```

Run the menu bar app with:

```sh
open CCLimits.app
```

If validating that it launched:

```sh
pgrep -fl CCLimits
```

If rebuilding while the app is already running, stop the existing process first:

```sh
pkill -x CCLimits || true
bash build.sh
open CCLimits.app
```

## Development notes

- Keep the app dependency-free unless explicitly asked otherwise.
- Prefer simple AppKit/Foundation APIs that compile with the system Swift toolchain.
- `CCLimits.app/` is generated and ignored by git; change `main.swift` or `build.sh` instead.
- Preserve the app as an `LSUIElement` menu bar utility with no Dock icon unless the user asks for a different behavior.
- The app depends on the macOS keychain item named `Claude Code-credentials` and on `~/.codex/auth.json`; avoid logging tokens or credential payloads.
- Network calls should remain asynchronous and UI updates should happen on the main queue.

## Testing / verification

There is currently no automated test suite. For changes, at minimum:

1. Run `bash build.sh`.
2. Launch with `open CCLimits.app`.
3. Confirm the process is running with `pgrep -fl CCLimits`.
4. For UI changes, visually inspect the menu bar item and menu behavior.

## Zen mode: how the formula was chosen

Zen mode answers one question: will this limit run out before it resets? A percentage alone cannot, because 84% is fine half an hour before the reset and 40% is trouble one hour into the window. The user-facing rules are in `README.md`; this section keeps the reasoning. The code is `TrackedLimit` and `zenColor` in `main.swift`.

### The formula

```
speed       = percent spent / time it took
timeToLimit = (100 - used) / speed
pace        = timeToReset / timeToLimit
```

It is a straight line on purpose. The user asked for a simple linear forecast, so no smoothing, weighting or usage history on disk.

`pace` is measured against what is left, not against an even 100% / window length. That way `x1` always means "exactly until the reset", and `pace > 1` and "runs out early" are the same statement.

### Which period the speed is measured over

| Option | Verdict |
| --- | --- |
| A. Average since the window started, for both limits | Rejected. Needs no history but reacts slowly: a burst followed by a break keeps warning long after, and a late burst can be missed. |
| B. The last hour, for both limits | Rejected. Right for the 5-hour limit, but the weekly forecast would panic during every working hour because it ignores nights and weekends. |
| C. The last hour for the 5-hour limit, the whole window so far for the weekly one | Chosen. Same formula, only `lookback` differs. |

Samples live in memory only. Until one is an hour old, such as after a restart, the 5-hour limit falls back to the average since the window started.

### Rules against noise

- Quiet for the first 5% of a window (15 minutes of 5 hours, about 8 hours of a week), where a few percent look like a huge speed.
- Quiet when the shortfall is under 5% of the window, so the status item does not flicker around the boundary.
- The forecast is computed only when new data arrives and stored as a date (`limitAt`). Redraws count down to it. Recomputing on every redraw with stale usage would make the speed drop and the time left grow between polls.

### Accepted consequences

- In the last 8 hours of a week, a weekly limit that will run out early gives no warning until it is exhausted. This follows from the 5% shortfall rule.
- After an hour without usage the 5-hour limit goes quiet, even at 95%.
- An exhausted limit is always shown, in red and without a pace.

### Display decisions

- All calm is one gray checkmark. Claude Code always keeps the left slot, so when only Codex has a problem the checkmark stays in front of it and no labels are needed.
- The weekly limit appears after the 5-hour one and is told apart by the weekday in its reset time.
- Amber and red are the same colors as in the regular mode. Red means 30 minutes or less to the limit.
- Zen mode always watches Codex, whatever Enable Codex support says, so that menu item is ticked and disabled while Zen mode is on. The saved choice is not changed.

### When changing it

- `site/app.js` has its own copy of the forecast for the demos. It uses only the average since the window started. Keep the 5% rules, the 30-minute threshold and the time format in sync with `main.swift`.
- Update the Zen mode section of `README.md`, the Zen mode question on the site and `PRODUCT.md`.
- The images in `img/` whose names start with `zen-`, and `img/percentages.png`, were drawn by `renderStatusImage` with demo numbers. Redraw them if the status item changes.
