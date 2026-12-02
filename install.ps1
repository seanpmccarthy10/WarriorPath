<#
  WarriorPath installer for WoW Forever (Windows).

  The repo is private: you need to be added as a collaborator, and to be signed in to GitHub CLI.
  One-time setup (PowerShell):
    winget install --id GitHub.cli
    gh auth login            (choose GitHub.com, then "Login with a web browser")
  Then, to install or update:
    gh api repos/seanpmccarthy10/WarriorPath/contents/install.ps1 -H "Accept: application/vnd.github.raw" | Out-String | iex

  It finds your WoW Forever folder (...\World of Warcraft\_forever_), downloads the latest WarriorPath
  release (or the latest code if no release is published), and puts it in Interface\AddOns\WarriorPath,
  replacing any older copy. Your settings and learned data are kept: WoW stores those in the WTF folder.

  If your game is somewhere the script can't find, set the path first:
    $WarriorPathGame = "D:\Games\World of Warcraft"
#>
param(
  [string]$Path = $WarriorPathGame,
  [string]$Repo = "seanpmccarthy10/WarriorPath"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Find-ForeverFolder {
  param([string]$Given)
  $candidates = New-Object System.Collections.Generic.List[string]
  if ($Given) {
    $g = $Given.TrimEnd('\')
    # accept the WoW folder, the _forever_ folder, or the AddOns folder
    if ($g -match '\\Interface\\AddOns$') { $g = Split-Path (Split-Path $g) }
    if ((Split-Path $g -Leaf) -eq '_forever_') { $g = Split-Path $g }
    $candidates.Add($g)
  } else {
    foreach ($key in @('HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',
                       'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft')) {
      try {
        $ip = (Get-ItemProperty -Path $key -ErrorAction Stop).InstallPath
        if ($ip) { $candidates.Add((Split-Path $ip.TrimEnd('\'))) }   # InstallPath points at a flavor folder
      } catch { }
    }
    if (${env:ProgramFiles(x86)}) { $candidates.Add((Join-Path ${env:ProgramFiles(x86)} 'World of Warcraft')) }
    if ($env:ProgramFiles) { $candidates.Add((Join-Path $env:ProgramFiles 'World of Warcraft')) }
    foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
      foreach ($sub in @('World of Warcraft', 'Games\World of Warcraft', 'Program Files (x86)\World of Warcraft',
                         'Program Files\World of Warcraft', 'Battle.net\World of Warcraft')) {
        $candidates.Add((Join-Path $d.Root $sub))
      }
    }
  }
  foreach ($c in ($candidates | Select-Object -Unique)) {
    $f = Join-Path $c '_forever_'
    if (Test-Path $f) { return $f }
  }
  return $null
}

$forever = Find-ForeverFolder -Given $Path
if (-not $forever) {
  Write-Host "Couldn't find WoW Forever (a '_forever_' folder inside your World of Warcraft folder)." -ForegroundColor Yellow
  Write-Host "Run it again with -Path, pointing at your World of Warcraft folder (see the README)."
  return
}
$addons = Join-Path $forever 'Interface\AddOns'
Write-Host "WoW Forever found: $forever"

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("WarriorPath_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  $zip = Join-Path $tmp 'WarriorPath.zip'
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "GitHub CLI (gh) isn't installed. Run: winget install --id GitHub.cli   then: gh auth login"
  }
  $token = (& gh auth token 2>$null | Out-String).Trim()
  if (-not $token) { throw "You're not signed in to GitHub CLI. Run: gh auth login" }
  $headers = @{ 'Authorization' = "Bearer $token"; 'User-Agent' = 'WarriorPath-installer'; 'X-GitHub-Api-Version' = '2022-11-28' }
  $source = $null
  try {
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers
    $asset = $rel.assets | Where-Object { $_.name -like 'WarriorPath*.zip' } | Select-Object -First 1
    if ($asset) {
      $h = $headers.Clone(); $h['Accept'] = 'application/octet-stream'
      Invoke-WebRequest -Uri $asset.url -Headers $h -OutFile $zip -UseBasicParsing
      $source = "release $($rel.tag_name)"
    }
  } catch {
    if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) {
      # no release yet - or no access; the next request tells which
    } else { throw }
  }
  if (-not $source) {
    try {
      Invoke-WebRequest -Uri "https://api.github.com/repos/$Repo/zipball/main" -Headers $headers -OutFile $zip -UseBasicParsing
    } catch {
      throw "Couldn't download $Repo. Make sure you accepted the collaborator invite (check your GitHub email) and that 'gh auth login' used that account."
    }
    $source = "latest code on the main branch (no release published yet)"
  }
  Write-Host "Downloaded $source."

  $out = Join-Path $tmp 'x'
  Expand-Archive -Path $zip -DestinationPath $out -Force
  $toc = Get-ChildItem -Path $out -Recurse -Filter 'WarriorPath.toc' | Select-Object -First 1
  if (-not $toc) { throw "The download doesn't contain WarriorPath.toc." }
  $newAddon = $toc.Directory.FullName

  if (-not (Test-Path $addons)) { New-Item -ItemType Directory -Path $addons -Force | Out-Null }
  $dest = Join-Path $addons 'WarriorPath'
  if (Test-Path $dest) { Remove-Item -Path $dest -Recurse -Force }
  Copy-Item -Path $newAddon -Destination $dest -Recurse
  Write-Host "Installed WarriorPath to $dest" -ForegroundColor Green
  Write-Host "Restart the game (not just /reload) so WoW picks up the files. Type /wpath help in game."
} catch [System.UnauthorizedAccessException] {
  Write-Host "Windows blocked writing to $addons. Open PowerShell with 'Run as administrator' and run the command again." -ForegroundColor Yellow
} catch {
  Write-Host "Install failed: $($_.Exception.Message)" -ForegroundColor Red
} finally {
  Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
