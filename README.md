# cc-limits

Claude Code and Codex usage limits, always in your Mac's menu bar. Because the agent stopping mid-refactor is a bad way to check.

[cc-limits.morox.ai](https://cc-limits.morox.ai)

![The cc-limits menu open over a terminal, with demo numbers](site/og.png)

## Install

```sh
brew install morox-ai/tap/cc-limits
brew services start cc-limits
```

The formula compiles the app on your Mac, so it needs macOS 12 or newer and up-to-date Xcode Command Line Tools.

macOS may ask for keychain access on first launch. Choose "Always Allow" so the app can keep reading the credential unattended.

## What you see

The menu bar shows Claude Code on the left and Codex on the right. Each side has a progress bar, the percentage used and the reset time of the 5-hour window.

<img src="img/percentages.png" height="28" alt="Claude Code at 62% in amber, resets at 4:10. Codex at 24%, resets at 2:25.">

Bars stay monochrome until they matter: amber above 60%, red above 80%.

The menu adds the 7-day window for both, Enable Codex support, Zen mode, Refresh now (⌘R) and Quit (⌘Q).

Don't use Codex? Untick Enable Codex support. The app hides that side and stops reading the Codex credential.

A dim `∞` means that side has not loaded yet. Usually you are signed out, Codex is using an API key instead of a ChatGPT login, or keychain access has not been granted.

## Zen mode

84% is fine when the window resets in half an hour. 40% is trouble when it only took you one. Zen mode checks your pace against the reset and shows a limit only when you would run out first. It is off by default: tick Zen mode in the menu.

| Menu bar | What it means |
| --- | --- |
| <img src="img/zen-calm.png" height="28" alt="A gray checkmark"> | Everything lasts until its reset. |
| <img src="img/zen-amber.png" height="28" alt="62%, 4:10, x2.5, ~1h30m in amber"> | At this pace the 5-hour limit runs out before the reset at 4:10. |
| <img src="img/zen-red.png" height="28" alt="90%, 1:55, x3.9, ~23m in red"> | 30 minutes or less until you hit the limit. |
| <img src="img/zen-weekly.png" height="28" alt="58%, Mon 12:25, x1.8, ~2d4h in amber"> | The weekly limit is the problem. Its reset time includes the day. |
| <img src="img/zen-codex.png" height="28" alt="A gray checkmark, then 62%, 4:10, x2.5, ~1h30m in amber"> | Claude Code is fine, Codex is not. |
| <img src="img/zen-exhausted.png" height="28" alt="100%, 4:10 in red"> | You are out until 4:10. |

`x2.5` means you are spending 2.5 times faster than the rest of the window allows. `~1h30m` is the time left before you hit the limit.

### The formula

It is a straight line:

```
speed         = percent spent / time it took
time to limit = (100 - used) / speed
pace          = time to reset / time to limit
```

- **5-hour limit:** speed comes from the last hour, so it follows what you are doing now. Until the app has an hour of data, it uses the average since the window started.
- **Weekly limit:** speed is the average since the window started, so nights and weekends count.
- **Quiet start:** no forecast for the first 5% of a window. That is 15 minutes of the 5-hour one and about 8 hours of the weekly one.
- **Small shortfalls:** no warning if you would miss the reset by less than 5% of the window. For the weekly limit this means no warning in its last 8 hours, until it is exhausted.

Zen mode always watches Codex, even if you turned it off. While Zen mode is on, Enable Codex support is ticked and grayed out, and the app reads the Codex credential. Your own choice comes back when you turn Zen mode off.

## What it touches

There is no account to create or API key to enter. The app reuses the credentials already on your machine.

| Service | Credential | Usage endpoint |
| --- | --- | --- |
| Claude Code | `Claude Code-credentials` in the macOS keychain | `api.anthropic.com` |
| Codex | `~/.codex/auth.json`, from `codex login` with a ChatGPT account | `chatgpt.com` |

It polls every 5 minutes and talks to nothing else. There are no analytics and no server of its own. It never refreshes the Codex token, so it uses whatever Codex last saved.

The whole app is [one Swift file](main.swift) with no dependencies. It touches your credentials, so read it first.

## Good to know

These usage endpoints are not publicly documented, so an update on their side can break the app.

This is an independent project by [Morox](https://morox.ai), not affiliated with Anthropic or OpenAI. Claude Code and Codex belong to their owners.

## Uninstall

```sh
brew services stop cc-limits
brew uninstall cc-limits
brew untap morox-ai/tap
```

## Build from source

```sh
git clone https://github.com/morox-ai/cc-limits.git
cd cc-limits
bash build.sh
open CCLimits.app
```

`build.sh` compiles `main.swift` with the system Swift toolchain and assembles `CCLimits.app` in the repository root. There is no Xcode project.

The `cc-limits` script launches that build. Use `--rebuild` to rebuild first or `--foreground` to run the app in the current terminal.

To start your own build at login, run this from the repository root:

```sh
sed "s|/Users/you/Code/cc-limits|$PWD|" ai.morox.cc-limits.plist > ~/Library/LaunchAgents/ai.morox.cc-limits.plist
launchctl load ~/Library/LaunchAgents/ai.morox.cc-limits.plist
```

To stop it, run `launchctl unload ~/Library/LaunchAgents/ai.morox.cc-limits.plist`.

If the item stays on `∞` when started this way, the keychain prompt may have had nowhere to appear. Run `open CCLimits.app` once and choose "Always Allow".

## License

[MIT](LICENSE)
