// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package optimize

// -------------------------------------------------------------------------
// Apps
// -------------------------------------------------------------------------

// AppEntry is one installable application. Winget is the only supported
// backend today for the ID used to look packages up; Choco is a best-effort
// alternate ID for the small set of technicians who standardise on it.
type AppEntry struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Category    string `json:"category"`
	Description string `json:"description"`
	Winget      string `json:"winget"`
	Choco       string `json:"choco,omitempty"`
	FOSS        bool   `json:"foss"`
}

// Apps returns the curated install catalogue, grouped by category the same
// way the UI's filter bar presents them.
func Apps() []AppEntry {
	return []AppEntry{
		// Browsers
		{ID: "chrome", Name: "Google Chrome", Category: "Browsers", Winget: "Google.Chrome", Choco: "googlechrome", Description: "Google's Chromium-based browser."},
		{ID: "firefox", Name: "Mozilla Firefox", Category: "Browsers", Winget: "Mozilla.Firefox", Choco: "firefox", FOSS: true, Description: "Independent, open-source browser engine."},
		{ID: "brave", Name: "Brave", Category: "Browsers", Winget: "Brave.Brave", Choco: "brave", FOSS: true, Description: "Chromium-based browser with built-in tracker blocking."},
		{ID: "vivaldi", Name: "Vivaldi", Category: "Browsers", Winget: "VivaldiTechnologies.Vivaldi", Choco: "vivaldi", Description: "Highly customisable Chromium-based browser."},
		{ID: "opera", Name: "Opera", Category: "Browsers", Winget: "Opera.Opera", Choco: "opera", Description: "Chromium-based browser with a built-in VPN and ad blocker."},
		{ID: "tor", Name: "Tor Browser", Category: "Browsers", Winget: "TorProject.TorBrowser", FOSS: true, Description: "Firefox-based browser routed over the Tor network."},

		// Communications
		{ID: "discord", Name: "Discord", Category: "Communications", Winget: "Discord.Discord", Choco: "discord", Description: "Voice, video and text chat for communities."},
		{ID: "slack", Name: "Slack", Category: "Communications", Winget: "SlackTechnologies.Slack", Choco: "slack", Description: "Team messaging and workspace chat."},
		{ID: "zoom", Name: "Zoom", Category: "Communications", Winget: "Zoom.Zoom", Choco: "zoom", Description: "Video conferencing client."},
		{ID: "teams", Name: "Microsoft Teams", Category: "Communications", Winget: "Microsoft.Teams", Description: "Microsoft's chat and video meeting client."},
		{ID: "telegram", Name: "Telegram Desktop", Category: "Communications", Winget: "Telegram.TelegramDesktop", Choco: "telegram", FOSS: true, Description: "Cloud-synced messaging client."},
		{ID: "signal", Name: "Signal", Category: "Communications", Winget: "OpenWhisperSystems.Signal", Choco: "signal", FOSS: true, Description: "End-to-end encrypted messaging."},

		// Development
		{ID: "vscode", Name: "Visual Studio Code", Category: "Development", Winget: "Microsoft.VisualStudioCode", Choco: "vscode", FOSS: true, Description: "Lightweight, extensible code editor."},
		{ID: "git", Name: "Git", Category: "Development", Winget: "Git.Git", Choco: "git", FOSS: true, Description: "Distributed version control."},
		{ID: "nodejs", Name: "Node.js LTS", Category: "Development", Winget: "OpenJS.NodeJS.LTS", Choco: "nodejs-lts", FOSS: true, Description: "JavaScript runtime, long-term-support release."},
		{ID: "python", Name: "Python 3", Category: "Development", Winget: "Python.Python.3.12", Choco: "python", FOSS: true, Description: "Python interpreter and standard library."},
		{ID: "docker", Name: "Docker Desktop", Category: "Development", Winget: "Docker.DockerDesktop", Choco: "docker-desktop", Description: "Container runtime and desktop UI."},
		{ID: "postman", Name: "Postman", Category: "Development", Winget: "Postman.Postman", Choco: "postman", Description: "API request and testing client."},
		{ID: "githubdesktop", Name: "GitHub Desktop", Category: "Development", Winget: "GitHub.GitHubDesktop", Choco: "github-desktop", Description: "Graphical Git client for GitHub workflows."},
		{ID: "jetbrainstoolbox", Name: "JetBrains Toolbox", Category: "Development", Winget: "JetBrains.Toolbox", Description: "Installer and updater for JetBrains IDEs."},
		{ID: "winterm", Name: "Windows Terminal", Category: "Development", Winget: "Microsoft.WindowsTerminal", FOSS: true, Description: "Modern tabbed terminal host for Windows."},

		// Games
		{ID: "steam", Name: "Steam", Category: "Games", Winget: "Valve.Steam", Choco: "steam", Description: "PC game storefront and launcher."},
		{ID: "epicgames", Name: "Epic Games Launcher", Category: "Games", Winget: "EpicGames.EpicGamesLauncher", Choco: "epicgameslauncher", Description: "Epic's game storefront and launcher."},
		{ID: "goggalaxy", Name: "GOG Galaxy", Category: "Games", Winget: "GOG.Galaxy", Choco: "goggalaxy", Description: "GOG's DRM-optional game launcher."},
		{ID: "ubisoftconnect", Name: "Ubisoft Connect", Category: "Games", Winget: "Ubisoft.Connect", Choco: "ubisoft-connect", Description: "Ubisoft's game launcher."},
		{ID: "battlenet", Name: "Battle.net", Category: "Games", Winget: "Blizzard.BattleNet", Choco: "battle.net", Description: "Blizzard's game launcher."},

		// Microsoft Tools
		{ID: "powertoys", Name: "PowerToys", Category: "Microsoft Tools", Winget: "Microsoft.PowerToys", Choco: "powertoys", FOSS: true, Description: "Microsoft's power-user utilities (FancyZones, PowerRename, etc.)."},
		{ID: "dotnetruntime", Name: ".NET Desktop Runtime 8", Category: "Microsoft Tools", Winget: "Microsoft.DotNet.DesktopRuntime.8", Description: "Runtime required by many modern Windows apps."},
		{ID: "office", Name: "Microsoft 365 Apps", Category: "Microsoft Tools", Winget: "Microsoft.Office", Description: "Word, Excel, PowerPoint and Outlook via Click-to-Run."},

		// Multimedia Tools
		{ID: "vlc", Name: "VLC Media Player", Category: "Multimedia Tools", Winget: "VideoLAN.VLC", Choco: "vlc", FOSS: true, Description: "Plays almost any media format, no codec pack needed."},
		{ID: "obs", Name: "OBS Studio", Category: "Multimedia Tools", Winget: "OBSProject.OBSStudio", Choco: "obs-studio", FOSS: true, Description: "Screen recording and live streaming."},
		{ID: "audacity", Name: "Audacity", Category: "Multimedia Tools", Winget: "Audacity.Audacity", Choco: "audacity", FOSS: true, Description: "Multi-track audio editor."},
		{ID: "handbrake", Name: "HandBrake", Category: "Multimedia Tools", Winget: "HandBrake.HandBrake", Choco: "handbrake", FOSS: true, Description: "Video transcoder."},
		{ID: "spotify", Name: "Spotify", Category: "Multimedia Tools", Winget: "Spotify.Spotify", Choco: "spotify", Description: "Music streaming client."},
		{ID: "gimp", Name: "GIMP", Category: "Multimedia Tools", Winget: "GIMP.GIMP", Choco: "gimp", FOSS: true, Description: "Raster image editor."},
		{ID: "blender", Name: "Blender", Category: "Multimedia Tools", Winget: "BlenderFoundation.Blender", Choco: "blender", FOSS: true, Description: "3D modelling, animation and rendering."},
		{ID: "sharex", Name: "ShareX", Category: "Multimedia Tools", Winget: "ShareX.ShareX", Choco: "sharex", FOSS: true, Description: "Screenshot and screen-recording utility."},

		// Pro Tools
		{ID: "acrobatreader", Name: "Adobe Acrobat Reader", Category: "Pro Tools", Winget: "Adobe.Acrobat.Reader.64-bit", Choco: "adobereader", Description: "PDF viewer."},
		{ID: "notion", Name: "Notion", Category: "Pro Tools", Winget: "Notion.Notion", Choco: "notion", Description: "Notes, docs and project tracking."},
		{ID: "libreoffice", Name: "LibreOffice", Category: "Pro Tools", Winget: "TheDocumentFoundation.LibreOffice", Choco: "libreoffice-fresh", FOSS: true, Description: "Free office suite: Writer, Calc, Impress."},
		{ID: "everything", Name: "Everything", Category: "Pro Tools", Winget: "voidtools.Everything", Choco: "everything", Description: "Instant filename search."},
		{ID: "cpuz", Name: "CPU-Z", Category: "Pro Tools", Winget: "CPUID.CPU-Z", Choco: "cpu-z", Description: "CPU, motherboard and memory identification."},
		{ID: "hwinfo", Name: "HWiNFO", Category: "Pro Tools", Winget: "REALiX.HWiNFO", Choco: "hwinfo", Description: "In-depth hardware analysis and sensor monitoring."},

		// Selfhosted Tools
		{ID: "plex", Name: "Plex Media Server", Category: "Selfhosted Tools", Winget: "Plex.PlexMediaServer", Choco: "plexmediaserver", Description: "Home media server and library."},
		{ID: "syncthing", Name: "Syncthing", Category: "Selfhosted Tools", Winget: "Syncthing.Syncthing", Choco: "syncthing", FOSS: true, Description: "Peer-to-peer, self-hosted file sync."},
		{ID: "nextclouddesktop", Name: "Nextcloud Desktop", Category: "Selfhosted Tools", Winget: "Nextcloud.NextcloudDesktop", Choco: "nextcloud-client", FOSS: true, Description: "Sync client for a self-hosted Nextcloud server."},
		{ID: "qbittorrent", Name: "qBittorrent", Category: "Selfhosted Tools", Winget: "qBittorrent.qBittorrent", Choco: "qbittorrent", FOSS: true, Description: "BitTorrent client with a built-in search and web UI."},

		// Utilities
		{ID: "7zip", Name: "7-Zip", Category: "Utilities", Winget: "7zip.7zip", Choco: "7zip", FOSS: true, Description: "Archive manager, most formats."},
		{ID: "winrar", Name: "WinRAR", Category: "Utilities", Winget: "RARLab.WinRAR", Choco: "winrar", Description: "Archive manager."},
		{ID: "notepadplusplus", Name: "Notepad++", Category: "Utilities", Winget: "Notepad++.Notepad++", Choco: "notepadplusplus", FOSS: true, Description: "Lightweight source-code and text editor."},
		{ID: "rufus", Name: "Rufus", Category: "Utilities", Winget: "Rufus.Rufus", Choco: "rufus", FOSS: true, Description: "Bootable USB creator."},
		{ID: "treesizefree", Name: "TreeSize Free", Category: "Utilities", Winget: "JAMSoftware.TreeSizeFree", Choco: "treesizefree", Description: "Disk space usage breakdown by folder."},
		{ID: "wiztree", Name: "WizTree", Category: "Utilities", Winget: "AntibodySoftware.WizTree", Choco: "wiztree", Description: "Very fast disk space visualiser (reads the MFT directly)."},
	}
}

// AppCategories returns the category order the filter bar renders, derived
// from the catalogue rather than hand-duplicated.
func AppCategories() []string {
	seen := map[string]bool{}
	var out []string
	for _, a := range Apps() {
		if !seen[a.Category] {
			seen[a.Category] = true
			out = append(out, a.Category)
		}
	}
	return out
}

// -------------------------------------------------------------------------
// Tweaks
// -------------------------------------------------------------------------

// TweakSection groups tweaks into the four panels the UI renders.
type TweakSection string

const (
	SectionEssential   TweakSection = "essential"
	SectionAdvanced    TweakSection = "advanced"
	SectionPreference  TweakSection = "preference"
	SectionPerformance TweakSection = "performance"
)

// Tweak is one system change. Apply/Undo/Check are PowerShell fragments and
// are deliberately excluded from JSON — the frontend gets an id, a name and a
// description, never the implementation, so a compromised or buggy UI cannot
// smuggle its own script in under a known id.
type Tweak struct {
	ID          string       `json:"id"`
	Name        string       `json:"name"`
	Section     TweakSection `json:"section"`
	Description string       `json:"description"`
	Caution     bool         `json:"caution"`
	// LaptopWarning, if non-empty, is shown as a confirmation warning before
	// applying on a machine DetectDevice identified as a laptop. It never
	// hard-blocks — battery life is a tradeoff a technician can accept.
	LaptopWarning   string `json:"laptopWarning,omitempty"`
	RequiresRestart bool   `json:"requiresRestart"`
	// Toggle marks a Preference-section tweak whose current state can be
	// read back with Check, so the UI can render it as an on/off switch
	// rather than a fire-and-forget checkbox.
	Toggle bool `json:"toggle"`
	// OneShot tweaks (Disk Cleanup, Restore Point) have no undo — running
	// them again is the only "undo" that makes sense.
	OneShot bool `json:"oneShot"`

	// TimeoutSeconds bounds the Apply script. Zero means DefaultTweakTimeout.
	// Most tweaks write a registry value and finish instantly, but anything
	// that walks the filesystem (Disk Cleanup on a machine with a year of
	// temp files) legitimately runs for minutes, and being killed halfway
	// through a delete is both useless and untruthful about what it did.
	TimeoutSeconds int `json:"-"`

	Apply string `json:"-"`
	Undo  string `json:"-"`
	Check string `json:"-"`
}

// Tweaks returns the full catalogue across all four sections.
func Tweaks() []Tweak {
	var out []Tweak
	out = append(out, essentialTweaks()...)
	out = append(out, advancedTweaks()...)
	out = append(out, preferenceTweaks()...)
	out = append(out, performanceTweaks()...)
	return out
}

func essentialTweaks() []Tweak {
	return []Tweak{
		{
			ID: "activity_history_disable", Name: "Activity History - Disable", Section: SectionEssential,
			Description: "Stops Windows collecting and uploading your activity timeline.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'EnableActivityFeed' -Value 0 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'PublishUserActivities' -Value 0 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'UploadUserActivities' -Value 0 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'EnableActivityFeed' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'PublishUserActivities' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'UploadUserActivities' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "bitlocker_suspend", Name: "BitLocker - Disable", Section: SectionEssential, Caution: true,
			Description: "Suspends BitLocker protection on the system drive (not a full decrypt, resumable at any time).",
			Apply:       `Suspend-BitLocker -MountPoint $env:SystemDrive -RebootCount 0 -ErrorAction Stop`,
			Undo:        `Resume-BitLocker -MountPoint $env:SystemDrive -ErrorAction Stop`,
		},
		{
			ID: "consumer_features_disable", Name: "ConsumerFeatures - Disable", Section: SectionEssential,
			Description: "Blocks Windows from auto-installing suggested consumer apps.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableWindowsConsumerFeatures' -Value 1 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableWindowsConsumerFeatures' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "delivery_optimization_disable", Name: "Delivery Optimization - Disable", Section: SectionEssential,
			Description: "Stops this PC uploading Windows Update bytes to other PCs on the internet.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name 'DODownloadMode' -Value 0 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name 'DODownloadMode' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "disk_cleanup_run", Name: "Disk Cleanup - Run", Section: SectionEssential, OneShot: true,
			Description: "Empties the Recycle Bin and clears the user and Windows temp folders, and reports how much each one freed.",
			// Ten minutes, not the default two. Deleting a year of temp files
			// is I/O bound and a half-finished delete reported as "done" is
			// worse than a slow one.
			TimeoutSeconds: 600,
			// This script measures before it deletes and again afterwards, so
			// the technician is told what was actually removed rather than the
			// word "done". Anything still present after the delete was locked
			// by a running process and is reported as skipped instead of being
			// silently swallowed by -ErrorAction SilentlyContinue.
			Apply: `$ErrorActionPreference = 'SilentlyContinue'

function Measure-Tree {
    param([string]$Path)
    $bytes = [int64]0
    $count = 0
    if (Test-Path -LiteralPath $Path) {
        foreach ($f in (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue)) {
            $bytes += [int64]$f.Length
            $count++
        }
    }
    [pscustomobject]@{ Bytes = $bytes; Count = $count }
}

function Format-Size {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0} bytes' -f $Bytes)
}

function Measure-RecycleBin {
    $bytes = [int64]0
    $count = 0
    foreach ($disk in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        $m = Measure-Tree -Path (Join-Path $disk.DeviceID '$Recycle.Bin')
        $bytes += $m.Bytes
        $count += $m.Count
    }
    [pscustomobject]@{ Bytes = $bytes; Count = $count }
}

$userTemp = $env:TEMP
$winTemp  = Join-Path $env:WINDIR 'Temp'

$binBefore  = Measure-RecycleBin
$userBefore = Measure-Tree -Path $userTemp
$winBefore  = Measure-Tree -Path $winTemp

Clear-RecycleBin -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $userTemp '*') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $winTemp  '*') -Recurse -Force -ErrorAction SilentlyContinue

$binAfter  = Measure-RecycleBin
$userAfter = Measure-Tree -Path $userTemp
$winAfter  = Measure-Tree -Path $winTemp

$binFreed  = [int64]($binBefore.Bytes  - $binAfter.Bytes)
$userFreed = [int64]($userBefore.Bytes - $userAfter.Bytes)
$winFreed  = [int64]($winBefore.Bytes  - $winAfter.Bytes)
$total     = $binFreed + $userFreed + $winFreed

$skipped = $userAfter.Count + $winAfter.Count

$parts = New-Object System.Collections.ArrayList
[void]$parts.Add(('Recycle Bin ' + (Format-Size $binFreed) + ' (' + ($binBefore.Count - $binAfter.Count) + ' items)'))
[void]$parts.Add(('user temp ' + (Format-Size $userFreed) + ' (' + ($userBefore.Count - $userAfter.Count) + ' files)'))
[void]$parts.Add(('Windows temp ' + (Format-Size $winFreed) + ' (' + ($winBefore.Count - $winAfter.Count) + ' files)'))

$summary = 'Freed ' + (Format-Size $total) + ' - ' + ($parts -join ', ')
if ($skipped -gt 0) {
    $summary += ('; ' + $skipped + ' file(s) left in place because a running process holds them open')
}
Write-Output $summary`,
		},
		{
			ID: "end_task_right_click_enable", Name: "End Task With Right Click - Enable", Section: SectionEssential,
			Description: "Adds \"End task\" to the taskbar's right-click menu.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\TaskbarDeveloperSettings' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\TaskbarDeveloperSettings' -Name 'TaskbarEndTask' -Value 1 -Type DWord`,
			Undo: `Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\TaskbarDeveloperSettings' -Name 'TaskbarEndTask' -Value 0 -Type DWord -ErrorAction SilentlyContinue`,
		},
		{
			ID: "explorer_auto_folder_discovery_disable", Name: "File Explorer Automatic Folder Discovery - Disable", Section: SectionEssential,
			Description: "Stops Explorer guessing \"optimise this folder for\" on every folder you open — faster browsing on network shares.",
			Apply: `$p = 'HKCU:\SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell'
New-Item -Path $p -Force | Out-Null
Set-ItemProperty -Path $p -Name 'FolderType' -Value 'NotSpecified'`,
			Undo: `Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' -Name 'FolderType' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "hibernation_disable", Name: "Hibernation - Disable", Section: SectionEssential,
			Description:     "Removes the hibernate option and its hiberfil.sys reservation.",
			LaptopWarning:   "This machine looks like a laptop. Disabling hibernation also disables Fast Startup and removes a low-power resume option that laptops rely on more than desktops do.",
			Apply:           `powercfg /hibernate off`,
			Undo:            `powercfg /hibernate on`,
			RequiresRestart: false,
		},
		{
			ID: "location_tracking_disable", Name: "Location Tracking - Disable", Section: SectionEssential,
			Description: "Denies apps access to the location service system-wide.",
			Apply: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\lfsvc\Service\Configuration' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\lfsvc\Service\Configuration' -Name 'Status' -Value 0 -Type DWord`,
			Undo: `Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\lfsvc\Service\Configuration' -Name 'Status' -Value 1 -Type DWord -ErrorAction SilentlyContinue`,
		},
		{
			ID: "restore_point_create", Name: "Restore Point - Create", Section: SectionEssential, OneShot: true,
			Description: "Creates a system restore point named by date, before you start changing things.",
			Apply: `Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction SilentlyContinue
Checkpoint-Computer -Description "Drishti $(Get-Date -Format yyyy-MM-dd_HHmm)" -RestorePointType MODIFY_SETTINGS`,
		},
		{
			ID: "services_set_manual", Name: "Services - Set to Manual", Section: SectionEssential,
			Description: "Sets a short list of non-essential services (diagnostics telemetry, fax, retail demo, WMP network sharing) to Manual startup instead of Automatic.",
			Apply: `foreach ($svc in 'DiagTrack','dmwappushsvc','RetailDemo','WMPNetworkSvc','Fax') {
  Get-Service -Name $svc -ErrorAction SilentlyContinue | Set-Service -StartupType Manual -ErrorAction SilentlyContinue
}`,
			Undo: `foreach ($svc in 'DiagTrack','dmwappushsvc','RetailDemo','WMPNetworkSvc','Fax') {
  Get-Service -Name $svc -ErrorAction SilentlyContinue | Set-Service -StartupType Automatic -ErrorAction SilentlyContinue
}`,
		},
		{
			ID: "telemetry_disable", Name: "Telemetry - Disable", Section: SectionEssential,
			Description: "Sets diagnostic data to the minimum level the policy allows and stops the DiagTrack service.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -Value 0 -Type DWord
Get-Service -Name DiagTrack -ErrorAction SilentlyContinue | Stop-Service -Force -ErrorAction SilentlyContinue
Get-Service -Name DiagTrack -ErrorAction SilentlyContinue | Set-Service -StartupType Disabled -ErrorAction SilentlyContinue`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -ErrorAction SilentlyContinue
Get-Service -Name DiagTrack -ErrorAction SilentlyContinue | Set-Service -StartupType Automatic -ErrorAction SilentlyContinue
Get-Service -Name DiagTrack -ErrorAction SilentlyContinue | Start-Service -ErrorAction SilentlyContinue`,
		},
		{
			ID: "temp_files_remove", Name: "Temporary Files - Remove", Section: SectionEssential, OneShot: true,
			Description: "Deletes the contents of the user and system temp folders.",
			Apply: `Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$env:WINDIR\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
Write-Output 'Temporary files removed.'`,
		},
		{
			ID: "widgets_remove", Name: "Widgets - Remove", Section: SectionEssential,
			Description: "Uninstalls the Widgets board app and hides the taskbar Widgets icon.",
			Apply: `Get-AppxPackage -AllUsers *WebExperience* | Remove-AppxPackage -ErrorAction SilentlyContinue
New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests' -Value 0 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "wpbt_disable", Name: "Windows Platform Binary Table (WPBT) - Disable", Section: SectionEssential,
			Description: "Stops the firmware-supplied WPBT binary (often OEM \"support\" software) from running at boot.",
			Apply: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'DisableWpbtExecution' -Value 1 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'DisableWpbtExecution' -ErrorAction SilentlyContinue`,
		},
	}
}

func advancedTweaks() []Tweak {
	return []Tweak{
		{
			ID: "background_apps_disable", Name: "Background Apps - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Stops UWP apps running and receiving data while not in the foreground.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 1 -Type DWord`,
			Undo: `Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 0 -Type DWord -ErrorAction SilentlyContinue`,
		},
		{
			ID: "brave_debloat", Name: "Brave Browser - Debloat", Section: SectionAdvanced, Caution: true,
			Description: "Turns off Brave Rewards, Wallet, VPN promos and the AI chat sidebar via policy. Harmless if Brave isn't installed.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Name 'BraveRewardsDisabled' -Value 1 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Name 'BraveWalletDisabled' -Value 1 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Name 'BraveVPNDisabled' -Value 1 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Name 'BraveAIChatEnabled' -Value 0 -Type DWord`,
			Undo: `Remove-Item -Path 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' -Recurse -Force -ErrorAction SilentlyContinue`,
		},
		{
			ID: "date_time_utc", Name: "Date & Time - Set Time to UTC", Section: SectionAdvanced, Caution: true,
			Description: "Makes the hardware clock read UTC instead of local time — fixes clock drift on machines dual-booting Linux.",
			Apply: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' -Name 'RealTimeIsUniversal' -Value 1 -Type QWord`,
			Undo:            `Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' -Name 'RealTimeIsUniversal' -Value 0 -Type QWord -ErrorAction SilentlyContinue`,
			RequiresRestart: true,
		},
		{
			ID: "edge_debloat", Name: "Microsoft Edge - Debloat", Section: SectionAdvanced, Caution: true,
			Description: "Turns off Edge's first-run tour, personalised ads, shopping assistant and startup boost via policy.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name 'HideFirstRunExperience' -Value 1 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name 'PersonalizationReportingEnabled' -Value 0 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name 'ShowRecommendationsEnabled' -Value 0 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name 'EdgeShoppingAssistantEnabled' -Value 0 -Type DWord
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name 'StartupBoostEnabled' -Value 0 -Type DWord`,
			Undo: `Remove-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Recurse -Force -ErrorAction SilentlyContinue`,
		},
		{
			ID: "explorer_home_disable", Name: "File Explorer Home and Gallery - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Removes the \"Home\" landing page from File Explorer's navigation pane.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' -Name 'HubMode' -Value 1 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' -Name 'HubMode' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "fullscreen_optimizations_disable", Name: "Fullscreen Optimizations - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Turns off Windows' fullscreen exclusive-mode compatibility layer globally.",
			Apply: `New-Item -Path 'HKCU:\System\GameConfigStore' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_FSEBehaviorMode' -Value 2 -Type DWord
Set-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_FSEBehavior' -Value 2 -Type DWord
Set-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_DXGIHonorFSEWindowsCompatible' -Value 1 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_FSEBehaviorMode' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_FSEBehavior' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_DXGIHonorFSEWindowsCompatible' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "ipv6_disable", Name: "IPv6 - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Disables IPv6 on all adapters (Microsoft KB929852 DisabledComponents=0xFF).",
			Apply: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -Value 0xFF -Type DWord`,
			Undo:            `Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -ErrorAction SilentlyContinue`,
			RequiresRestart: true,
		},
		{
			ID: "ipv6_prefer_ipv4", Name: "IPv6 - Set IPv4 as Preferred", Section: SectionAdvanced, Caution: true,
			Description: "Keeps IPv6 enabled but makes Windows prefer IPv4 for dual-stack connections.",
			Apply: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -Value 0x20 -Type DWord`,
			Undo:            `Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' -Name 'DisabledComponents' -ErrorAction SilentlyContinue`,
			RequiresRestart: true,
		},
		{
			ID: "onedrive_remove", Name: "Microsoft OneDrive - Remove", Section: SectionAdvanced, Caution: true,
			Description: "Uninstalls OneDrive and removes its Explorer integration. Files already synced locally are not deleted.",
			Apply: `Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
$setup = "$env:SYSTEMROOT\SysWOW64\OneDriveSetup.exe"
if (-not (Test-Path $setup)) { $setup = "$env:SYSTEMROOT\System32\OneDriveSetup.exe" }
if (Test-Path $setup) { Start-Process $setup '/uninstall' -Wait -ErrorAction SilentlyContinue }
Remove-Item -Path "$env:LOCALAPPDATA\Microsoft\OneDrive" -Recurse -Force -ErrorAction SilentlyContinue`,
			RequiresRestart: false,
		},
		{
			ID: "rdp_unsigned_warnings_disable", Name: "RDP Unsigned File Warnings - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Stops the \"publisher could not be verified\" prompt when opening .rdp files from unknown publishers.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Microsoft\Terminal Server Client' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Terminal Server Client' -Name 'AuthenticationLevelOverride' -Value 0 -Type DWord`,
			Undo: `Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Terminal Server Client' -Name 'AuthenticationLevelOverride' -ErrorAction SilentlyContinue`,
		},
		{
			ID: "reserved_storage_disable", Name: "Disable Reserved Storage", Section: SectionAdvanced, Caution: true,
			Description:     "Frees the space Windows sets aside for its own updates and temp files.",
			Apply:           `Set-WindowsReservedStorageState -State Disabled`,
			Undo:            `Set-WindowsReservedStorageState -State Enabled`,
			RequiresRestart: true,
		},
		{
			ID: "right_click_menu_classic", Name: "Right-Click Menu Previous Layout - Enable", Section: SectionAdvanced, Caution: true,
			Description: "Restores the classic (pre-Windows 11) right-click context menu.",
			Apply: `$p = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
New-Item -Path $p -Force | Out-Null
Set-ItemProperty -Path $p -Name '(default)' -Value ''`,
			Undo:            `Remove-Item -Path 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}' -Recurse -Force -ErrorAction SilentlyContinue`,
			RequiresRestart: false,
		},
		{
			ID: "storage_sense_disable", Name: "Storage Sense - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Turns off Windows' automatic disk-space cleanup.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' -Name '01' -Value 0 -Type DWord`,
			Undo: `Set-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' -Name '01' -Value 1 -Type DWord -ErrorAction SilentlyContinue`,
		},
		{
			ID: "systray_notifications_disable", Name: "System Tray Notifications & Calendar - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Removes the Notification Center / calendar flyout from the taskbar clock.",
			Apply: `New-Item -Path 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer' -Name 'DisableNotificationCenter' -Value 1 -Type DWord`,
			Undo:            `Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer' -Name 'DisableNotificationCenter' -ErrorAction SilentlyContinue`,
			RequiresRestart: false,
		},
		{
			ID: "teredo_disable", Name: "Teredo - Disable", Section: SectionAdvanced, Caution: true,
			Description: "Disables the Teredo IPv6 tunnelling interface.",
			Apply:       `netsh interface teredo set state disabled`,
			Undo:        `netsh interface teredo set state default`,
		},
		{
			ID: "visual_effects_best_performance", Name: "Visual Effects - Set to Best Performance", Section: SectionAdvanced, Caution: true,
			Description: "Applies the same registry values as Advanced System Settings → Performance → \"Adjust for best performance\".",
			Apply: `Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'UserPreferencesMask' -Value ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) -Type Binary
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -Value 0 -Type String`,
			Undo: `Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'UserPreferencesMask' -Value ([byte[]](0x9E,0x1E,0x07,0x80,0x12,0x00,0x00,0x00)) -Type Binary
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name 'MinAnimate' -Value 1 -Type String`,
		},
		{
			ID: "windows_ai_disable", Name: "Windows AI - Disable And Remove", Section: SectionAdvanced, Caution: true,
			Description: "Turns off Copilot and Recall via policy and removes the Copilot app package.",
			Apply: `New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot' -Value 1 -Type DWord
New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Name 'DisableAIDataAnalysis' -Value 1 -Type DWord
Get-AppxPackage -AllUsers *Copilot* | Remove-AppxPackage -ErrorAction SilentlyContinue`,
			Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Name 'DisableAIDataAnalysis' -ErrorAction SilentlyContinue`,
		},
	}
}

func preferenceTweaks() []Tweak {
	// Every preference is a live toggle: Check must print exactly "1" (on) or
	// "0" (off) so the UI can render the switch without a separate state call
	// per item.
	return []Tweak{
		pref("bsod_verbose_mode", "BSoD Verbose Mode",
			"Shows the failing module and stop code on the blue screen instead of just a sad face.",
			`HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl`, "DisplayParameters", 1, 0),
		pref("dark_theme", "Dark Theme for Windows",
			"Switches apps and system chrome to the dark theme.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize`, "AppsUseLightTheme", 0, 1),
		pref("enable_long_paths", "Enable Long Paths",
			"Lifts the 260-character MAX_PATH limit for apps that opt in.",
			`HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem`, "LongPathsEnabled", 1, 0),
		pref("explorer_file_extensions", "File Explorer File Extensions",
			"Shows filename extensions in File Explorer.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "HideFileExt", 0, 1),
		pref("explorer_hidden_files", "File Explorer Hidden Files",
			"Shows hidden files and folders in File Explorer.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "Hidden", 1, 2),
		pref("game_mode", "Game Mode",
			"Lets Windows prioritise a foreground game's CPU/GPU scheduling.",
			`HKCU:\SOFTWARE\Microsoft\GameBar`, "AutoGameModeEnabled", 1, 0),
		pref("lock_screen_disable", "Lock Screen - Disable",
			"Skips straight to the sign-in prompt instead of showing the lock screen first.",
			`HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization`, "NoLockScreen", 1, 0),
		pref("logon_screen_acrylic_blur", "Logon Screen Acrylic Blur",
			"Enables the acrylic blur background behind the sign-in prompt.",
			`HKLM:\SOFTWARE\Policies\Microsoft\Windows\System`, "DisableAcrylicBackgroundOnLogon", 0, 1),
		pref("logon_verbose_mode", "Logon Verbose Mode",
			"Shows detailed status messages while Windows starts up and signs in.",
			`HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System`, "VerboseStatus", 1, 0),
		{
			ID: "mouse_acceleration", Name: "Mouse Acceleration", Section: SectionPreference, Toggle: true,
			Description: "Enables pointer acceleration (\"Enhance pointer precision\").",
			Apply: `Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSpeed' -Value '1' -Type String
Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold1' -Value '6' -Type String
Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold2' -Value '10' -Type String`,
			Undo: `Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseSpeed' -Value '0' -Type String
Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold1' -Value '0' -Type String
Set-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name 'MouseThreshold2' -Value '0' -Type String`,
			Check: `try { (Get-ItemProperty -Path 'HKCU:\Control Panel\Mouse' -Name MouseSpeed -ErrorAction Stop).MouseSpeed } catch {'0'}`,
		},
		pref("multiplane_overlay", "Multiplane Overlay",
			"Leaves the GPU's multiplane overlay path enabled (some GPU/driver combinations render more smoothly with it forced off).",
			`HKCU:\SOFTWARE\Microsoft\Avalon.Graphics`, "DisableMultiPlaneOverlay", 0, 1),
		pref("numlock_on_startup", "Num Lock on Startup",
			"Turns Num Lock on automatically at every sign-in.",
			`Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard`, "InitialKeyboardIndicators", 2, 0),
		prefLaptopWarn("s0_sleep_network", "S0 Sleep Network Connectivity",
			"Keeps Wi-Fi active during Modern Standby instead of suspending it — helps laptops that miss notifications while \"asleep\".",
			`HKLM:\SYSTEM\CurrentControlSet\Control\Power`, "PlatformAoAcOverride", 1, 0, "", true),
		prefLaptopWarn("s3_sleep", "S3 Sleep",
			"Forces legacy S3 sleep instead of Modern Standby on hardware that supports both.",
			`HKLM:\SYSTEM\CurrentControlSet\Control\Power`, "CsEnabled", 0, 1, "Requires a restart to take effect.", true),
		pref("scrollbars_always_visible", "Scrollbars Always Visible",
			"Keeps scrollbars visible instead of only showing them while scrolling.",
			`HKCU:\Control Panel\Accessibility`, "DynamicScrollbars", 0, 1),
		pref("start_menu_bing_search", "Start Menu Bing Search",
			"Includes web results from Bing in Start menu search.",
			`HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer`, "BingSearchEnabled", 1, 0),
		pref("start_menu_recommendations", "Start Menu Recommendations",
			"Shows the \"Recommended\" recently-used files section in the Start menu.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "Start_IrisRecommendations", 1, 0),
		{
			ID: "sticky_keys", Name: "Sticky Keys", Section: SectionPreference, Toggle: true,
			Description: "Enables the Sticky Keys accessibility shortcut (five Shift presses).",
			Apply: `New-Item -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name 'Flags' -Value '506' -Type String`,
			Undo:  `Set-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name 'Flags' -Value '58' -Type String -ErrorAction SilentlyContinue`,
			Check: `try { $v=(Get-ItemProperty -Path 'HKCU:\Control Panel\Accessibility\StickyKeys' -Name Flags -ErrorAction Stop).Flags; if ($v -eq '506') {'1'} else {'0'} } catch {'0'}`,
		},
		prefLaptopWarn("systray_battery_percentage", "System Tray Battery Percentage",
			"Shows the exact battery percentage next to the taskbar battery icon.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "SystemTrayBatteryPercentage", 1, 0, "", false),
		pref("taskbar_centered_icons", "Taskbar Centered Icons",
			"Centers taskbar icons instead of left-aligning them.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "TaskbarAl", 1, 0),
		pref("taskbar_search_icon", "Taskbar Search Icon",
			"Shows the search icon/box on the taskbar.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search`, "SearchboxTaskbarMode", 1, 0),
		pref("taskbar_task_view_icon", "Taskbar Task View Icon",
			"Shows the Task View button on the taskbar.",
			`HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced`, "ShowTaskViewButton", 1, 0),
		{
			ID: "window_snapping", Name: "Window Snapping", Section: SectionPreference, Toggle: true,
			Description: "Enables dragging a window to a screen edge to snap it.",
			Apply:       `Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WindowArrangementActive' -Value '1' -Type String`,
			Undo:        `Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WindowArrangementActive' -Value '0' -Type String -ErrorAction SilentlyContinue`,
			Check:       `try { (Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WindowArrangementActive -ErrorAction Stop).WindowArrangementActive } catch {'1'}`,
		},
	}
}

// pref builds a simple DWORD-backed toggle: onValue is written by Apply,
// offValue by Undo, and Check reports which one is currently set (defaulting
// to off if the value has never been written).
func pref(id, name, description, path, name_ string, onValue, offValue int) Tweak {
	return Tweak{
		ID: id, Name: name, Section: SectionPreference, Toggle: true, Description: description,
		Apply: `New-Item -Path '` + path + `' -Force | Out-Null
Set-ItemProperty -Path '` + path + `' -Name '` + name_ + `' -Value ` + itoa(onValue) + ` -Type DWord`,
		Undo: `New-Item -Path '` + path + `' -Force | Out-Null
Set-ItemProperty -Path '` + path + `' -Name '` + name_ + `' -Value ` + itoa(offValue) + ` -Type DWord`,
		Check: `try { $v = (Get-ItemProperty -Path '` + path + `' -Name '` + name_ + `' -ErrorAction Stop).'` + name_ + `'; if ($v -eq ` + itoa(onValue) + `) {'1'} else {'0'} } catch { '0' }`,
	}
}

// prefLaptopWarn is pref plus a note that this setting specifically trades
// off laptop battery/connectivity behaviour, shown as a confirmation warning
// only when DetectDevice reports a laptop.
func prefLaptopWarn(id, name, description, path, name_ string, onValue, offValue int, restartNote string, laptopRelevant bool) Tweak {
	t := pref(id, name, description, path, name_, onValue, offValue)
	if restartNote != "" {
		t.Description += " " + restartNote
		t.RequiresRestart = true
	}
	if laptopRelevant {
		t.LaptopWarning = "This setting changes power/connectivity behaviour that matters more on battery than on mains power. Review before applying on a laptop."
	}
	return t
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}

func performanceTweaks() []Tweak {
	const ultimateGUID = "e9a42b02-d5df-448d-aa00-03f14749eb61"
	const balancedGUID = "381b4222-f694-41f0-9685-ff5bb260df2e"
	return []Tweak{
		{
			ID: "ultimate_performance_enable", Name: "Ultimate Performance Profile - Enable", Section: SectionPerformance,
			Caution:       true,
			LaptopWarning: "Ultimate Performance keeps every core parked at high power and disables several battery-saving idle states. On a laptop this trades battery life and heat for a marginal desktop-workload benefit. Not recommended off charger.",
			Description:   "Duplicates and activates the hidden Ultimate Performance power plan.",
			Apply: `$existing = powercfg -list | Select-String 'Ultimate Performance'
if (-not $existing) {
  powercfg -duplicatescheme ` + ultimateGUID + ` | Out-Null
}
$guid = (powercfg -list | Select-String 'Ultimate Performance' | ForEach-Object { ($_ -split '\s+')[3] } | Select-Object -First 1)
if ($guid) { powercfg -setactive $guid }`,
		},
		{
			ID: "ultimate_performance_disable", Name: "Ultimate Performance Profile - Disable", Section: SectionPerformance,
			Description: "Switches back to the Balanced power plan and removes the Ultimate Performance scheme.",
			Apply: `powercfg -setactive ` + balancedGUID + `
powercfg -list | Select-String 'Ultimate Performance' | ForEach-Object {
  $guid = ($_ -split '\s+')[3]
  if ($guid) { powercfg -delete $guid }
}`,
		},
	}
}

// -------------------------------------------------------------------------
// Windows optional features
// -------------------------------------------------------------------------

// Feature is a Windows optional/DISM feature toggled through
// Enable-WindowsOptionalFeature (or bcdedit for the two boot-menu entries).
type Feature struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`

	Enable string `json:"-"`
}

func Features() []Feature {
	return []Feature{
		{ID: "netfx3", Name: ".NET Framework (Versions 2, 3, 4) - Enable",
			Description: "Enables the legacy .NET Framework 3.5 feature that many older apps still need.",
			Enable:      `Enable-WindowsOptionalFeature -Online -FeatureName NetFx3 -All -NoRestart`},
		{ID: "hyperv", Name: "Hyper-V - Enable",
			Description: "Enables Windows' built-in hypervisor and VM management tools.",
			Enable:      `Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart`},
		{ID: "legacy_f8_disable", Name: "Legacy F8 Boot Recovery - Disable",
			Description: "Uses the standard (F8-less) boot menu policy.",
			Enable:      `bcdedit /set '{current}' bootmenupolicy standard`},
		{ID: "legacy_f8_enable", Name: "Legacy F8 Boot Recovery - Enable",
			Description: "Restores the classic \"press F8 for Advanced Boot Options\" behaviour.",
			Enable:      `bcdedit /set '{current}' bootmenupolicy legacy`},
		{ID: "legacy_media", Name: "Legacy Media Components (WMP, DirectPlay) - Enable",
			Description: "Installs Windows Media Player and the legacy DirectPlay component some older games need.",
			Enable: `Enable-WindowsOptionalFeature -Online -FeatureName WindowsMediaPlayer -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName LegacyComponents -All -NoRestart`},
		{ID: "nfs", Name: "Network File System (NFS) - Enable",
			Description: "Installs the NFS client, server and administration components.",
			Enable:      `Enable-WindowsOptionalFeature -Online -FeatureName ServicesForNFS-ClientOnly,ClientForNFS-Infrastructure,NFS-Administration -All -NoRestart`},
		{ID: "registry_backup", Name: "Registry Backup (Daily Task 12:30am) - Enable",
			Description: "Turns back on Windows' built-in periodic registry backup to C:\\Windows\\System32\\config\\RegBack.",
			Enable: `New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Configuration Manager' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Configuration Manager' -Name 'EnablePeriodicBackup' -Value 1 -Type DWord`},
		{ID: "sandbox", Name: "Windows Sandbox - Enable",
			Description: "Enables the disposable, isolated Windows Sandbox VM.",
			Enable:      `Enable-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -All -NoRestart`},
		{ID: "wsl", Name: "Windows Subsystem for Linux (WSL) - Enable",
			Description: "Enables WSL and the virtual machine platform it depends on.",
			Enable: `Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart`},
	}
}

// -------------------------------------------------------------------------
// One-shot fixes
// -------------------------------------------------------------------------

type Fix struct {
	ID              string `json:"id"`
	Name            string `json:"name"`
	Description     string `json:"description"`
	RequiresRestart bool   `json:"requiresRestart"`

	Command string `json:"-"`
}

func Fixes() []Fix {
	return []Fix{
		{ID: "autologon_run", Name: "AutoLogon - Run",
			Description: "Opens Windows' own \"User Accounts\" dialog to configure automatic sign-in. The password is entered there directly by you — this toolkit never sees or stores it.",
			Command:     `control userpasswords2`},
		{ID: "network_reset", Name: "Network - Reset", RequiresRestart: true,
			Description: "Resets Winsock and the IP stack, then releases/renews the IP lease and flushes DNS.",
			Command: `netsh winsock reset
netsh int ip reset
ipconfig /release
ipconfig /renew
ipconfig /flushdns
Write-Output 'Network reset complete. Restart to finish resetting Winsock.'`},
		{ID: "ntp_enable", Name: "NTP Server - Enable",
			Description: "Sets the Windows Time service to Automatic, starts it, and forces an immediate resync.",
			Command: `Set-Service w32time -StartupType Automatic
Start-Service w32time
w32tm /resync`},
		{ID: "system_corruption_scan", Name: "Smart Repair - DISM & SFC (auto) - Run", RequiresRestart: true,
			Description: "Runs quietly inside the app with a live progress log. Checks the component store with DISM, repairs it only if actually damaged, then runs SFC. Reports what each step found. 5-30 min. (To watch it in a live console window instead, use the Repair Chain button in the header.)",
			Command: `$ErrorActionPreference = 'Continue'

# SFC writes its output as UTF-16. When that output is redirected - which is
# exactly what happens when the toolkit captures it - a consumer expecting the
# OEM code page renders it as "..W.i.n.d.o.w.s" with a null between every
# character. Announcing the console encoding up front is what makes SFC's
# result readable instead of garbage.
$previousEncoding = [Console]::OutputEncoding
try { [Console]::OutputEncoding = [System.Text.Encoding]::Unicode } catch { }

$summary = New-Object System.Collections.ArrayList
$restartNeeded = $false

# Runs a long native tool (DISM/SFC) without blocking this script, so we can
# print a heartbeat while it works. Without one, DISM and SFC emit nothing for
# 10-20 minutes and the live log looks frozen. Output is captured to a temp
# file and returned whole (these tools suppress their progress bar when their
# output is redirected anyway).
function Invoke-WatchedNative {
    param([string]$File, [string[]]$Arguments, [string]$Label, [System.Text.Encoding]$Encoding)
    if (-not $Encoding) { $Encoding = [System.Text.Encoding]::UTF8 }
    $outFile = [System.IO.Path]::GetTempFileName()
    $errFile = [System.IO.Path]::GetTempFileName()
    try {
        $proc = Start-Process -FilePath $File -ArgumentList $Arguments -NoNewWindow -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $start = Get-Date
        $lastBeat = 0
        while (-not $proc.HasExited) {
            Start-Sleep -Seconds 3
            $elapsed = [int]((Get-Date) - $start).TotalSeconds
            if ($elapsed -ge $lastBeat + 10) {
                $lastBeat = $elapsed
                $mm = [int]($elapsed / 60)
                $ss = $elapsed % 60
                Write-Output ('  {0}: still working... {1}:{2:00} elapsed' -f $Label, $mm, $ss)
            }
        }
        $proc.WaitForExit()
        Start-Sleep -Milliseconds 200
        $stdout = ''
        $stderr = ''
        try { $stdout = [System.IO.File]::ReadAllText($outFile, $Encoding) } catch { }
        try { $stderr = [System.IO.File]::ReadAllText($errFile, $Encoding) } catch { }
        $joined = $stdout
        if ($stderr.Trim()) { $joined = $joined + [Environment]::NewLine + $stderr }
        return [pscustomobject]@{ Code = $proc.ExitCode; Text = $joined }
    }
    finally {
        Remove-Item $outFile, $errFile -Force -ErrorAction SilentlyContinue
    }
}

try {
    # -- Step 1: read the corruption flag -------------------------------------
    # CheckHealth costs seconds because it only reports what a PREVIOUS scan
    # recorded. It can say "no corruption" on a genuinely broken store that has
    # never been scanned, so it informs the technician but never decides.
    Write-Output '=== Step 1 of 3: DISM /CheckHealth (reads the stored flag, seconds) ==='
    $r = Invoke-WatchedNative -File 'Dism.exe' -Arguments @('/Online','/Cleanup-Image','/CheckHealth') -Label 'CheckHealth'
    Write-Output $r.Text
    $checkText = $r.Text
    if ($r.Code -eq 3010) { $restartNeeded = $true }

    # -- Step 2: the authoritative scan ---------------------------------------
    Write-Output ''
    Write-Output '=== Step 2 of 3: DISM /ScanHealth (full scan of the component store, 5-10 minutes) ==='
    $r = Invoke-WatchedNative -File 'Dism.exe' -Arguments @('/Online','/Cleanup-Image','/ScanHealth') -Label 'ScanHealth'
    Write-Output $r.Text
    $scanCode = $r.Code
    $scanText = $r.Text
    if ($scanCode -eq 3010) { $restartNeeded = $true }

    $storeRepairable = ($scanText -match 'repairable')
    $storeHealthy    = ($scanText -match 'No component store corruption detected')

    if ($storeRepairable) {
        # -- Step 2b: repair, but only because the scan found something --------
        # RestoreHealth downloads replacement payload from Windows Update and is
        # the slow part of the whole job. Running it on a store the scan just
        # certified as healthy spends twenty minutes to achieve nothing, so it
        # is gated on evidence rather than run unconditionally.
        Write-Output ''
        Write-Output '=== Component store IS damaged - running DISM /RestoreHealth (10-20 minutes) ==='
        $r = Invoke-WatchedNative -File 'Dism.exe' -Arguments @('/Online','/Cleanup-Image','/RestoreHealth') -Label 'RestoreHealth'
        Write-Output $r.Text
        $restoreCode = $r.Code
        $restoreText = $r.Text
        if ($restoreCode -eq 3010) { $restartNeeded = $true }

        if ($restoreCode -eq 0 -or $restoreCode -eq 3010) {
            [void]$summary.Add('component store was damaged and DISM repaired it')
        } elseif ($restoreText -match '0x800f081f') {
            [void]$summary.Add('component store is damaged and DISM could NOT repair it: the replacement files were not found (0x800F081F). Windows Update is unreachable or blocked by policy - mount a matching Windows ISO and repeat with /Source:WIM:<drive>:\sources\install.wim:1 /LimitAccess')
        } else {
            [void]$summary.Add(('component store is damaged and DISM repair FAILED with 0x{0:X8}' -f $restoreCode))
        }
    } elseif ($storeHealthy) {
        [void]$summary.Add('component store is healthy, so no DISM repair was needed')
    } else {
        [void]$summary.Add(('component store scan returned an unclear result (exit 0x{0:X8}) - read the DISM log' -f $scanCode))
    }

    # -- Step 3: SFC, always, and always last ---------------------------------
    # SFC repairs protected system files by copying known-good copies OUT of the
    # component store. Running it before DISM - the order most scripts on the
    # internet use - asks it to repair from a source that may itself be broken,
    # which is why those scripts so often end with "unable to fix some of them"
    # and a second run.
    Write-Output ''
    Write-Output '=== Step 3 of 3: SFC /scannow (repairs system files from the store, 5-15 minutes) ==='
    $r = Invoke-WatchedNative -File 'sfc.exe' -Arguments @('/scannow') -Label 'SFC' -Encoding ([System.Text.Encoding]::Unicode)
    Write-Output $r.Text
    $sfcText = $r.Text

    if ($sfcText -match 'did not find any integrity violations') {
        [void]$summary.Add('SFC found no damaged system files')
    } elseif ($sfcText -match 'successfully repaired them') {
        [void]$summary.Add('SFC found damaged system files and repaired all of them')
        $restartNeeded = $true
    } elseif ($sfcText -match 'unable to fix some of them') {
        [void]$summary.Add('SFC found damaged system files it could NOT repair - the unrepairable file names are in CBS.log')
    } elseif ($sfcText -match 'could not perform the requested operation') {
        [void]$summary.Add('SFC could not run - this usually means a pending servicing operation; restart and run it again')
    } elseif ($sfcText -match 'another servicing or repair operation') {
        [void]$summary.Add('SFC refused to start because another servicing operation is in progress - wait for Windows Update to settle and retry')
    } else {
        [void]$summary.Add('SFC finished with an unrecognised result - read its output above')
    }

    # -- What to read next ----------------------------------------------------
    Write-Output ''
    Write-Output '=== Result ==='
    foreach ($line in $summary) { Write-Output ('- ' + $line) }

    if ($sfcText -match 'unable to fix some of them') {
        $cbs    = Join-Path $env:WINDIR 'Logs\CBS\CBS.log'
        $report = Join-Path $env:USERPROFILE 'Desktop\sfc-unrepairable.txt'
        Write-Output ''
        Write-Output 'Extracting the unrepairable file names from CBS.log...'
        # findstr rather than Select-String: CBS.log routinely runs to hundreds
        # of megabytes and this avoids pulling it all into memory.
        & findstr.exe /C:'[SR]' $cbs > $report 2>$null
        if (Test-Path -LiteralPath $report) {
            Write-Output ('Servicing entries written to ' + $report)
            Write-Output 'Search it for "cannot repair member file" to see exactly which files are damaged.'
        }
    }

    if ($restartNeeded) {
        Write-Output ''
        Write-Output 'A RESTART is required to finish these repairs.'
    }
}
finally {
    try { [Console]::OutputEncoding = $previousEncoding } catch { }
}`},
		{ID: "windows_update_reset", Name: "Windows Update - Reset",
			Description: "Stops the update services, renames SoftwareDistribution and catroot2, and restarts the services — the standard fix for a stuck Windows Update.",
			Command: `Stop-Service wuauserv,bits,cryptsvc,msiserver -Force -ErrorAction SilentlyContinue
$stamp = Get-Date -Format yyyyMMddHHmmss
Rename-Item "$env:WINDIR\SoftwareDistribution" "SoftwareDistribution.$stamp.bak" -ErrorAction SilentlyContinue
Rename-Item "$env:WINDIR\System32\catroot2" "catroot2.$stamp.bak" -ErrorAction SilentlyContinue
Start-Service wuauserv,bits,cryptsvc,msiserver -ErrorAction SilentlyContinue
Write-Output 'Windows Update service state reset.'`},
		{ID: "bitlocker_recovery_ids", Name: "BitLocker - Recovery Assistant",
			Description: "Lists every BitLocker volume, prints the recovery key ID you look up in Active Directory, and tells you exactly what to do next for each protector type. Read-only - it never unlocks or changes anything.",
			Command: `$ErrorActionPreference = 'Continue'
$mbde = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
if (-not (Test-Path $mbde)) { $mbde = 'manage-bde.exe' }

$elevated = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $elevated) {
    Write-Output 'NOT ELEVATED. manage-bde needs administrator rights to read protectors.'
    Write-Output 'Close the toolkit and reopen it as administrator, then run this again.'
    return
}

Write-Output '=== BitLocker volumes on this machine ==='
$status = & $mbde -status 2>&1 | Out-String
Write-Output $status

$vols = [regex]::Matches($status, '(?im)^\s*Volume\s+([A-Za-z]):') | ForEach-Object { $_.Groups[1].Value + ':' }
if (-not $vols) {
    Write-Output 'No BitLocker-capable volume was reported. Confirm the drive is connected and has a drive letter.'
    return
}

foreach ($v in $vols) {
    Write-Output ''
    Write-Output ('================ ' + $v + ' ================')
    $prot = & $mbde -protectors -get $v 2>&1 | Out-String
    Write-Output $prot

    $ids = [regex]::Matches($prot, 'ID:\s*\{([0-9A-Fa-f\-]+)\}')
    $hasNumeric  = ($prot -match 'Numerical Password')
    $hasTpm      = ($prot -match 'TPM')
    $hasExternal = ($prot -match 'External Key')
    $hasPass     = ($prot -match 'Password:' -or $prot -match 'Passphrase')
    $locked      = ($status -match ($v + '[\s\S]*?Lock Status:\s*Locked') )

    Write-Output '  ----- WHAT TO DO NEXT -----'

    if ($ids.Count -gt 0) {
        Write-Output '  Recovery key ID(s) - THIS is what you search Active Directory for:'
        foreach ($m in $ids) { Write-Output ('      ' + $m.Groups[1].Value) }
    }

    if ($hasNumeric) {
        Write-Output '  [GOOD] A recovery password exists for this volume.'
        Write-Output '         1. Copy the key ID above.'
        Write-Output '         2. On a WRITABLE domain controller (not an RODC), search AD for it:'
        Write-Output '            Get-ADObject -LDAPFilter "(name=*<KEY-ID>*)" -Properties msFVE-RecoveryPassword'
        Write-Output '            or use the toolkit tools\Find-BitLockerInAD.ps1 -KeyId <KEY-ID>'
        Write-Output '         3. Unlock with the 48-digit password it returns:'
        Write-Output ('            manage-bde -unlock ' + $v + ' -RecoveryPassword <48-digits>')
    }
    if ($hasTpm) {
        Write-Output '  [INFO] TPM protector present - this volume auto-unlocked on its ORIGINAL machine.'
        Write-Output '         If that original computer still exists and boots, the drive may auto-unlock'
        Write-Output '         there, and  manage-bde -protectors -get  on it prints the password directly.'
    }
    if ($hasExternal) {
        Write-Output '  [INFO] External Key (.BEK) protector - look for a .BEK file on a USB stick, the IT'
        Write-Output '         share, or  %SystemRoot%\System32\Recovery  on the original host machine.'
    }
    if ($hasPass) {
        Write-Output '  [INFO] A passphrase protector exists - ask around and check the IT password vault.'
    }
    if (-not $hasNumeric -and -not $hasTpm -and -not $hasExternal -and -not $hasPass) {
        if ($prot -match 'Fully Decrypted|Protection Off' -or $status -match ($v + '[\s\S]*?Percentage Encrypted:\s*0')) {
            Write-Output '  This volume is not encrypted - nothing to recover here.'
        } else {
            Write-Output '  No standard protector was recognised. Paste this whole output for a read.'
        }
    }
}

Write-Output ''
Write-Output '=== Reminder ==='
Write-Output 'A read-only domain controller (RODC) does NOT store BitLocker passwords - they show blank'
Write-Output 'there. Always search a WRITABLE DC, or restore a writable DC backup into an isolated VM.`},
		{ID: "winget_reinstall", Name: "WinGet - Reinstall",
			Description: "Re-registers the already-installed App Installer package. If it isn't installed, opens its Microsoft Store listing so you can install it from there — this toolkit does not fetch it directly.",
			Command: `try {
  Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop
  Write-Output 'WinGet re-registered.'
} catch {
  Start-Process 'ms-windows-store://pdp/?productid=9NBLGGH4NNS1'
  Write-Output 'Opened the Store listing for App Installer — install/update it from there.'
}`},
	}
}

// -------------------------------------------------------------------------
// Legacy Windows panels — safe launches of built-in applets, nothing else.
// -------------------------------------------------------------------------

type LegacyPanel struct {
	ID   string `json:"id"`
	Name string `json:"name"`

	Command string   `json:"-"`
	Args    []string `json:"-"`
}

func LegacyPanels() []LegacyPanel {
	return []LegacyPanel{
		{ID: "computer_management", Name: "Computer Management", Command: "compmgmt.msc"},
		{ID: "control_panel", Name: "Control Panel", Command: "control.exe"},
		{ID: "mouse_properties", Name: "Mouse Properties", Command: "main.cpl"},
		{ID: "network_connections", Name: "Network Connections", Command: "ncpa.cpl"},
		{ID: "power_panel", Name: "Power Panel", Command: "powercfg.cpl"},
		{ID: "printer_panel", Name: "Printer Panel", Command: "control.exe", Args: []string{"printers"}},
		{ID: "programs_features", Name: "Programs and Features", Command: "appwiz.cpl"},
		{ID: "region", Name: "Region", Command: "intl.cpl"},
		{ID: "security_maintenance", Name: "Security and Maintenance", Command: "wscui.cpl"},
		{ID: "sound_settings", Name: "Sound Settings", Command: "mmsys.cpl"},
		{ID: "system_properties", Name: "System Properties", Command: "sysdm.cpl"},
		{ID: "time_and_date", Name: "Time and Date", Command: "timedate.cpl"},
		{ID: "windows_firewall", Name: "Windows Defender Firewall", Command: "firewall.cpl"},
		{ID: "windows_restore", Name: "Windows Restore", Command: "rstrui.exe"},
	}
}
