<#
.SYNOPSIS
    Kelola PATH user (atau machine / sesi) dari CLI — list, tambah, hapus,
    hapus duplikat, dan pindah posisi entri — tanpa edit registry manual.
.DESCRIPTION
    Membaca dan menulis PATH lewat [Environment] di Windows (registry
    HKCU\Environment untuk User, HKLM untuk Machine), jadi perubahannya
    permanen dan langsung terbaca terminal baru. Setelah mengubah User
    atau Machine PATH, sesi PowerShell saat ini ikut diperbarui
    ($env:Path disusun ulang dari Machine + User).

    -Scope Process hanya mengubah PATH sesi saat ini (berguna buat testing
    dan buat sesi sekali pakai); perubahan ini hilang saat sesi ditutup.

    Entri yang tidak ada di disk tetap ditampilkan (status Missing) dan
    tidak dihapus otomatis — hapus manual dengan -Remove.
.PARAMETER Add
    Tambah satu entri ke PATH. Entri yang sudah ada (case-insensitive)
    tidak ditambah dua kali. Path yang tidak ada di disk ditolak, kecuali
    dengan -Force.
.PARAMETER Remove
    Hapus satu entri dari PATH. Bisa berupa path lengkap atau nomor urut
    (1-based) seperti yang tampil di daftar.
.PARAMETER Dedupe
    Hapus entri duplikat (case-insensitive), pertahankan kemunculan pertama.
.PARAMETER Move
    Nomor urut (1-based) entri yang mau dipindah. Wajib dipakai bersama -To.
.PARAMETER To
    Nomor urut tujuan untuk -Move.
.PARAMETER Scope
    User (default), Machine (butuh Administrator), atau Process (sesi ini saja).
.PARAMETER AsJson
    Tampilkan daftar sebagai JSON, bukan tabel.
.PARAMETER ExportCsv
    Simpan daftar ke file CSV.
.PARAMETER Quiet
    Jangan tampilkan tabel/daftar; hanya pesan hasil dan error.
.PARAMETER Force
    Izinkan -Add untuk path yang tidak ada di disk.
.EXAMPLE
    .\env-path.ps1
    Tampilkan semua entri User PATH dengan nomor, status, dan tanda duplikat.
.EXAMPLE
    .\env-path.ps1 -Add 'C:\Tools\bin'
    Tambah C:\Tools\bin ke User PATH (paling belakang).
.EXAMPLE
    .\env-path.ps1 -Remove 3
    Hapus entri nomor 3 dari User PATH.
.EXAMPLE
    .\env-path.ps1 -Dedupe -AsJson
    Hapus duplikat, lalu tampilkan daftar hasilnya sebagai JSON.
.EXAMPLE
    .\env-path.ps1 -Move 5 -To 1
    Pindah entri nomor 5 ke posisi pertama.
.EXAMPLE
    .\env-path.ps1 -Scope Machine -Add 'C:\Tools\bin'
    Tambah ke Machine PATH (jalankan sebagai Administrator).
.NOTES
    Exit code: 0 OK / 1 tidak ada entri atau tidak ada yang berubah /
    2 salah pakai atau error (misal scope User/Machine di luar Windows,
    Machine tanpa Administrator, path tidak ditemukan).

    Belum diuji di Windows asli — baru logika + baca/tulis PATH sesi yang
    diuji di PowerShell 7.4.6 Linux (lihat tests/smoke.ps1).
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string]$Add,
    [string]$Remove,
    [switch]$Dedupe,
    [int]$Move = 0,
    [int]$To = 0,
    [ValidateSet('User', 'Machine', 'Process')]
    [string]$Scope = 'User',
    [switch]$AsJson,
    [string]$ExportCsv,
    [switch]$Quiet,
    [switch]$Force
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Version = '1.0.0'
$script:Sep = [IO.Path]::PathSeparator

function Write-Fail {
    param([string]$Message, [int]$Code = 2)
    Write-Error $Message -ErrorAction Continue
    exit $Code
}

function Get-ProcessPath {
    # Di Windows nama variabelnya 'Path'; di Linux/macOS 'PATH' (case-sensitive).
    if ($IsWindows) { return $env:Path }
    if ($null -ne $env:PATH) { return $env:PATH }
    return $env:Path
}

function Set-ProcessPath {
    param([string]$Value)
    if ($IsWindows) { $env:Path = $Value } else { $env:PATH = $Value }
}

function Get-PathString {
    param([string]$PathScope)
    if ($PathScope -eq 'Process') {
        return (Get-ProcessPath)
    }
    if (-not $IsWindows) {
        Write-Fail "Scope '$PathScope' hanya tersedia di Windows (PATH disimpan di registry). Di sistem ini pakai -Scope Process."
    }
    return [Environment]::GetEnvironmentVariable('Path', $PathScope)
}

function Set-PathString {
    param([string]$PathScope, [string]$Value)
    if ($PathScope -eq 'Process') {
        Set-ProcessPath -Value $Value
        return
    }
    [Environment]::SetEnvironmentVariable('Path', $Value, $PathScope)
    # Perbarui sesi saat ini juga: PATH sesi = Machine + User.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($machine) { $parts += $machine }
    if ($user) { $parts += $user }
    $env:Path = ($parts -join $script:Sep)
}

function Split-PathEntries {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return @() }
    $entries = @()
    foreach ($part in $Value.Split($script:Sep)) {
        if ($part -ne '') { $entries += $part }
    }
    return $entries
}

function Get-EntryObjects {
    param([string[]]$Entries)
    $seen = @{}
    $objects = @()
    for ($i = 0; $i -lt $Entries.Count; $i++) {
        $entry = $Entries[$i]
        $key = $entry.ToLowerInvariant()
        $dup = $seen.ContainsKey($key)
        if (-not $dup) { $seen[$key] = $true }
        $exists = Test-Path -LiteralPath $entry
        $objects += [pscustomobject]@{
            Index     = $i + 1
            Path      = $entry
            Exists    = $exists
            Duplicate = $dup
        }
    }
    return $objects
}

function Show-Entries {
    param([string[]]$Entries)
    $objects = @(Get-EntryObjects -Entries $Entries)
    if ($ExportCsv) {
        $objects | Export-Csv -LiteralPath $ExportCsv -NoTypeInformation -Encoding UTF8
    }
    if ($AsJson) {
        $objects | ConvertTo-Json -Depth 3
        return
    }
    if ($Quiet) { return }
    if ($objects.Count -eq 0) {
        Write-Host "PATH ($Scope) kosong."
        return
    }
    $width = ($objects | ForEach-Object { $_.Path.Length } | Measure-Object -Maximum).Maximum
    $header = ('{0,3}  {1,-' + $width + '}  {2,-8}  {3}') -f '#', 'Path', 'Status', 'Catatan'
    Write-Host $header
    Write-Host ('-' * $header.Length)
    foreach ($o in $objects) {
        $status = if ($o.Exists) { 'OK' } else { 'Missing' }
        $note = if ($o.Duplicate) { 'duplikat' } else { '' }
        Write-Host (('{0,3}  {1,-' + $width + '}  {2,-8}  {3}') -f $o.Index, $o.Path, $status, $note)
    }
    $missing = @($objects | Where-Object { -not $_.Exists }).Count
    $dups = @($objects | Where-Object { $_.Duplicate }).Count
    $summary = "$($objects.Count) entri"
    if ($missing -gt 0) { $summary += ", $missing tidak ada di disk" }
    if ($dups -gt 0) { $summary += ", $dups duplikat" }
    Write-Host $summary
}

function Test-IsAdmin {
    if (-not $IsWindows) { return $false }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# --- validasi kombinasi aksi ---
$actions = @()
if ($Add) { $actions += 'Add' }
if ($Remove) { $actions += 'Remove' }
if ($Dedupe) { $actions += 'Dedupe' }
if ($Move -ne 0 -or $To -ne 0) { $actions += 'Move' }
if ($actions.Count -gt 1) {
    Write-Fail "Hanya satu aksi dalam sekali jalan: $($actions -join ', ')."
}
if ($Move -ne 0 -xor $To -ne 0) {
    Write-Fail "-Move dan -To harus dipakai berpasangan."
}

if ($Scope -eq 'Machine' -and -not (Test-IsAdmin)) {
    Write-Fail "Scope Machine butuh Administrator. Jalankan PowerShell sebagai Administrator, atau pakai -Scope User."
}

$current = Get-PathString -PathScope $Scope
$entries = @(Split-PathEntries -Value $current)

# --- tanpa aksi: tampilkan daftar ---
if ($actions.Count -eq 0) {
    Show-Entries -Entries $entries
    if ($entries.Count -eq 0) { exit 1 }
    exit 0
}

# --- tambah ---
if ($Add) {
    $target = $Add.Trim()
    if ($target -eq '') { Write-Fail "-Add butuh path yang tidak kosong." }
    if ($target.Contains($script:Sep)) {
        Write-Fail "Satu entri PATH tidak boleh mengandung pemisah '$($script:Sep)'."
    }
    $lower = $target.ToLowerInvariant()
    $existsAlready = $false
    foreach ($e in $entries) {
        if ($e.ToLowerInvariant() -eq $lower) { $existsAlready = $true; break }
    }
    if ($existsAlready) {
        if (-not $Quiet) { Write-Host "'$target' sudah ada di PATH ($Scope), tidak ditambah." }
        Show-Entries -Entries $entries
        exit 0
    }
    if (-not (Test-Path -LiteralPath $target)) {
        if (-not $Force) {
            Write-Fail "'$target' tidak ada di disk. Tambah dengan -Force kalau memang sengaja."
        }
        Write-Warning "'$target' tidak ada di disk, tetap ditambah karena -Force."
    }
    if ($PSCmdlet.ShouldProcess("PATH ($Scope)", "Tambah '$target'")) {
        $entries += $target
        Set-PathString -PathScope $Scope -Value ($entries -join $script:Sep)
    }
    if (-not $Quiet) { Write-Host "Ditambah ke PATH ($Scope): $target" }
    Show-Entries -Entries $entries
    exit 0
}

# --- hapus ---
if ($Remove) {
    $target = $Remove.Trim()
    $index = -1
    $asInt = 0
    if ([int]::TryParse($target, [ref]$asInt)) {
        if ($asInt -ge 1 -and $asInt -le $entries.Count) {
            $index = $asInt - 1
        }
    }
    if ($index -eq -1) {
        $lower = $target.ToLowerInvariant()
        for ($i = 0; $i -lt $entries.Count; $i++) {
            if ($entries[$i].ToLowerInvariant() -eq $lower) { $index = $i; break }
        }
    }
    if ($index -eq -1) {
        Write-Fail "'$target' tidak ditemukan di PATH ($Scope)." -Code 1
    }
    $removed = $entries[$index]
    if ($PSCmdlet.ShouldProcess("PATH ($Scope)", "Hapus '$removed'")) {
        $newEntries = @()
        for ($i = 0; $i -lt $entries.Count; $i++) {
            if ($i -ne $index) { $newEntries += $entries[$i] }
        }
        Set-PathString -PathScope $Scope -Value ($newEntries -join $script:Sep)
        $entries = $newEntries
    }
    if (-not $Quiet) { Write-Host "Dihapus dari PATH ($Scope): $removed" }
    Show-Entries -Entries $entries
    exit 0
}

# --- hapus duplikat ---
if ($Dedupe) {
    $seen = @{}
    $newEntries = @()
    $removedCount = 0
    foreach ($e in $entries) {
        $key = $e.ToLowerInvariant()
        if ($seen.ContainsKey($key)) {
            $removedCount++
            continue
        }
        $seen[$key] = $true
        $newEntries += $e
    }
    if ($removedCount -eq 0) {
        if (-not $Quiet) { Write-Host "Tidak ada duplikat di PATH ($Scope)." }
        Show-Entries -Entries $entries
        exit 1
    }
    if ($PSCmdlet.ShouldProcess("PATH ($Scope)", "Hapus $removedCount entri duplikat")) {
        Set-PathString -PathScope $Scope -Value ($newEntries -join $script:Sep)
        $entries = $newEntries
    }
    if (-not $Quiet) { Write-Host "Dihapus $removedCount entri duplikat dari PATH ($Scope)." }
    Show-Entries -Entries $entries
    exit 0
}

# --- pindah posisi ---
if ($Move -ne 0) {
    if ($Move -lt 1 -or $Move -gt $entries.Count) {
        Write-Fail "Nomor -Move $Move di luar jangkauan (1..$($entries.Count))."
    }
    if ($To -lt 1 -or $To -gt $entries.Count) {
        Write-Fail "Nomor -To $To di luar jangkauan (1..$($entries.Count))."
    }
    if ($Move -eq $To) {
        if (-not $Quiet) { Write-Host "Entri $Move sudah di posisi $To, tidak ada yang berubah." }
        Show-Entries -Entries $entries
        exit 1
    }
    $moved = $entries[$Move - 1]
    if ($PSCmdlet.ShouldProcess("PATH ($Scope)", "Pindah '$moved' dari posisi $Move ke $To")) {
        $list = [System.Collections.Generic.List[string]]::new()
        foreach ($e in $entries) { $list.Add($e) }
        $list.RemoveAt($Move - 1)
        $list.Insert($To - 1, $moved)
        $entries = @($list)
        Set-PathString -PathScope $Scope -Value ($entries -join $script:Sep)
    }
    if (-not $Quiet) { Write-Host "Dipindah: '$moved' dari posisi $Move ke $To." }
    Show-Entries -Entries $entries
    exit 0
}
