<#
.SYNOPSIS
  Lists, adds or removes programs in which Weasel stays completely off.

.DESCRIPTION
  Weasel reads the list from the REG_SZ value
  HKEY_LOCAL_MACHINE\SOFTWARE\Rime\Weasel\BypassApps (64-bit registry view).
  In a listed program the Weasel text service installs nothing: no key
  handling, no language bar, no session, as if Weasel were not installed.
  Use it for games that misbehave even in ascii_mode.

  Entries are exe file names (not paths), case-insensitive. Changes apply to
  programs started afterwards. Adding or removing asks for administrator
  rights (UAC); listing does not.

.EXAMPLE
  .\weasel-bypass.ps1 add arma3_x64.exe arma3.exe
.EXAMPLE
  .\weasel-bypass.ps1 remove arma3.exe
.EXAMPLE
  .\weasel-bypass.ps1 list
#>
param(
  [Parameter(Position = 0)]
  [ValidateSet('list', 'add', 'remove')]
  [string]$Action = 'list',
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
  [string[]]$Names = @()
)

$ErrorActionPreference = 'Stop'
$SubKey = 'SOFTWARE\Rime\Weasel'
$ValueName = 'BypassApps'

function Get-BaseKey {
  [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
}

function Read-BypassList {
  $base = Get-BaseKey
  try {
    $k = $base.OpenSubKey($SubKey)
    if (-not $k) { return @() }
    try { $v = [string]$k.GetValue($ValueName, '') } finally { $k.Close() }
  } finally { $base.Close() }
  @($v -split '[;,\s]+' | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
}

function Write-BypassList([string[]]$names) {
  $base = Get-BaseKey
  try {
    $k = $base.CreateSubKey($SubKey)
    try {
      if ($names.Count -eq 0) { $k.DeleteValue($ValueName, $false) }
      else { $k.SetValue($ValueName, ($names -join ';'), [Microsoft.Win32.RegistryValueKind]::String) }
    } finally { $k.Close() }
  } finally { $base.Close() }
}

function Show-BypassList {
  $names = Read-BypassList
  if ($names.Count -eq 0) { Write-Host 'BypassApps is empty: Weasel runs in every program.' }
  else { Write-Host 'Weasel stays off in:'; $names | ForEach-Object { Write-Host "  $_" } }
}

function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# exe file names only: drop any path, add .exe when missing
function ConvertTo-ExeName([string]$n) {
  $n = [IO.Path]::GetFileName($n.Trim().Trim('"'))
  if (-not $n) { return $null }
  if (-not $n.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $n += '.exe' }
  $n.ToLowerInvariant()
}

if ($Action -eq 'list') { Show-BypassList; return }
$Names = @($Names | ForEach-Object { $_ -split ',' } | Where-Object { $_.Trim() })
if ($Names.Count -eq 0) { Write-Error "Give one or more exe names, e.g.: weasel-bypass.ps1 $Action arma3_x64.exe" }

if (-not (Test-Admin)) {
  # re-run elevated with the same arguments, then show the result here
  $items = $Names | ForEach-Object { '"' + ($_ -replace '"', '') + '"' }
  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), $Action) + $items
  $host_exe = (Get-Process -Id $PID).Path
  $p = Start-Process -FilePath $host_exe -ArgumentList $argList -Verb RunAs -Wait -PassThru
  if ($p.ExitCode -ne 0) { Write-Error "The elevated run failed (exit code $($p.ExitCode))." }
  Show-BypassList
  return
}

# (PowerShell names are case-insensitive: $list, not $names, next to $Names)
$list = New-Object 'System.Collections.Generic.List[string]'
Read-BypassList | ForEach-Object { $list.Add($_) }
foreach ($item in $Names) {
  $n = ConvertTo-ExeName $item
  if (-not $n) { continue }
  if ($Action -eq 'add') { if (-not $list.Contains($n)) { $list.Add($n) } }
  else { [void]$list.Remove($n) }
}
Write-BypassList $list.ToArray()
Show-BypassList
Write-Host 'Takes effect in programs started from now on.'
