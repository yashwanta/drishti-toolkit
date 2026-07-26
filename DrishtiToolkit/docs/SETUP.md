# Setup

You said nothing is installed yet. This is the complete list, in order.

## What to install

| Tool | Why | Get it |
|---|---|---|
| **Go 1.22+** | The core, the CLI, and the thing that compiles to one portable `.exe`. | https://go.dev/dl/ |
| **Node.js 20 LTS** | Builds the React/TypeScript frontend. Not needed at runtime — the output is embedded into the binary. | https://nodejs.org/en/download |
| **Wails CLI v2** | Wraps Go + frontend into a WebView2 desktop app. Installed via Go, see below. | `go install github.com/wailsapp/wails/v2/cmd/wails@latest` |
| **Git** | Optional but recommended. The build stamps the commit hash into the binary. | https://git-scm.com/download/win |
| **WebView2 runtime** | Needed to *run* the GUI, not to build it. Preinstalled on Windows 11 and on nearly all Windows 10 machines. | https://developer.microsoft.com/microsoft-edge/webview2/ |

Nothing here needs to exist on the machines you *repair* — only on the machine you build on. The shipped artifact is one `.exe` plus a folder of `.ps1` files.

## Automated setup

```powershell
cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
powershell -ExecutionPolicy Bypass -File .\build\setup-dev.ps1
```

It installs anything missing via winget, adds `%USERPROFILE%\go\bin` to PATH, resolves Go modules, and runs `npm install`. Safe to re-run.

**Open a new terminal afterwards.** PATH changes do not reach a session that is already open, and this is the single most common reason the first build fails.

## Manual setup

```powershell
winget install --id GoLang.Go --exact
winget install --id OpenJS.NodeJS.LTS --exact
winget install --id Git.Git --exact
# new terminal here
go install github.com/wailsapp/wails/v2/cmd/wails@latest
```

Then add `%USERPROFILE%\go\bin` to your user PATH so the `wails` command resolves.

Verify:

```powershell
go version      # go1.22 or newer
node -v         # v20 or newer
wails version   # v2.9.x
```

If `wails doctor` reports anything missing, fix that before building — it checks for the WebView2 runtime and the Windows build tooling more thoroughly than the setup script does.

## Building

```powershell
cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
go mod tidy
.\build\build.ps1 -Version 3.0.0 -Zip
```

Output lands in `dist\DrishtiToolkit\` — that folder is the portable toolkit. Copy it to a USB stick as-is.

To sign it (recommended before handing it to techs — an unsigned binary that touches BitLocker and account state will trip SmartScreen and every EDR you own):

```powershell
.\build\build.ps1 -Version 3.0.0 -Sign -CertSubject "Your Org" -Zip
```

## Developing

```powershell
wails dev
```

Live-reloads the React frontend and rebuilds Go on change. Run it from an **elevated** terminal, otherwise every module that needs admin will be greyed out and you will spend an afternoon debugging the wrong thing.

To work on the UI alone without the Go backend, `cd frontend && npm run dev` — `bridge.ts` falls back to mock data so the page renders in a plain browser.

## Testing the pipe end to end

The fastest proof that Go, PowerShell, and the schema all agree:

```powershell
# Run one engine directly and inspect its raw output
powershell -NoProfile -ExecutionPolicy Bypass -File .\engines\Hardware.ps1 -ResultPath .\test.json
Get-Content .\test.json | ConvertFrom-Json | Format-List

# Then the same thing through the Go core
.\build\bin\DrishtiToolkit.exe scan -modules Hardware -format text
```

If the first works and the second does not, the problem is in the Go runner. If neither works, it is the engine. That split is the whole reason the three channels are separate.

## Troubleshooting

**`wails: command not found`** — `%USERPROFILE%\go\bin` is not on PATH, or you did not open a new terminal.

**`pattern all:frontend/dist: no matching files found`** — run `npm run build` in `frontend/` first. A placeholder `dist/index.html` is committed so this should not happen on a clean checkout.

**GUI opens blank** — WebView2 runtime is missing or damaged. Reinstall it from the link above. In WinPE this is expected; use the CLI.

**Modules all report "requires elevation"** — the app is not running as administrator. In production the binary requests elevation on launch; under `wails dev` it inherits your terminal's privilege level.

**Engine runs but the core says "wrote no result file"** — the engine crashed before `Complete-Module`. Check `Data\work\<module>-*.log` for the transcript.
