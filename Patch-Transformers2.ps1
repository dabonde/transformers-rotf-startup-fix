<#
.SYNOPSIS
    Patches Transformers2.exe (Transformers: Revenge of the Fallen) to fix the
    MSVCR80.dll (0xc000000d) startup crash when a Virtual Display Driver is installed.

.PARAMETER ExePath
    Optional path to Transformers2.exe. If omitted, checks the script directory,
    current working directory, Windows Registry, or opens a file picker dialog.

.PARAMETER Restore
    Restores Transformers2.exe from Transformers2.exe.bak.

.PARAMETER NonInteractive
    Suppresses GUI dialogs and end-of-script pause prompts (useful for automation/testing).
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$ExePath,

    [switch]$Restore,

    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class PeChecksum {
    [DllImport("imagehlp.dll", SetLastError = true)]
    public static extern IntPtr CheckSumMappedFile(
        byte[] BaseAddress,
        uint FileLength,
        out uint HeaderSum,
        out uint CheckSum
    );
}
"@

function Find-BytePattern {
    param(
        [byte[]]$Buffer,
        [byte[]]$Pattern
    )
    $matches = New-Object System.Collections.Generic.List[int]
    $limit = $Buffer.Length - $Pattern.Length
    $first = $Pattern[0]
    for ($i = 0; $i -le $limit; $i++) {
        if ($Buffer[$i] -ne $first) { continue }
        $ok = $true
        for ($j = 1; $j -lt $Pattern.Length; $j++) {
            if ($Buffer[$i + $j] -ne $Pattern[$j]) {
                $ok = $false
                break
            }
        }
        if ($ok) { $matches.Add($i) }
    }
    return ,$matches.ToArray()
}

function Resolve-Transformers2Exe {
    param([string]$Candidate, [bool]$AllowDialog)

    if ($Candidate) {
        if (Test-Path -LiteralPath $Candidate -PathType Container) {
            $Candidate = Join-Path $Candidate 'Transformers2.exe'
        }
        if (Test-Path -LiteralPath $Candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $Candidate).Path
        }
        throw "Transformers2.exe not found at: $Candidate"
    }

    $searchCandidates = @(
        (Join-Path $PSScriptRoot 'Transformers2.exe'),
        (Join-Path (Get-Location).Path 'Transformers2.exe')
    )

    foreach ($regPath in @(
        'HKLM:\SOFTWARE\WOW6432Node\Activision\Transformers2',
        'HKLM:\SOFTWARE\Activision\Transformers2'
    )) {
        $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($props) {
            foreach ($propName in @('InstallPath', 'Path')) {
                $val = $props.$propName
                if ($val) {
                    $searchCandidates += (Join-Path $val 'Transformers2.exe')
                }
            }
        }
    }

    foreach ($path in $searchCandidates) {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    if ($AllowDialog) {
        Add-Type -AssemblyName System.Windows.Forms
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Select Transformers2.exe (Transformers: Revenge of the Fallen)'
        $dlg.Filter = 'Transformers2.exe|Transformers2.exe|Executable Files (*.exe)|*.exe'
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            return $dlg.FileName
        }
    }

    throw "Could not locate Transformers2.exe automatically. Place this script in the game folder or pass -ExePath 'C:\Path\To\Transformers2.exe'."
}

function Clear-StaleLockFile {
    $lockFile = Join-Path $env:APPDATA 'Activision\Transformers2\__LOCK__'
    if (Test-Path -LiteralPath $lockFile -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $lockFile -Force -ErrorAction Stop
            Write-Host "[OK] Removed stale crash lock file: $lockFile" -ForegroundColor Green
        } catch {
            Write-Host "[INFO] Lock file is currently in use (game may be running): $lockFile" -ForegroundColor Yellow
        }
    }
}

try {
    Write-Host "=== Transformers: Revenge of the Fallen — Virtual Display Startup Crash Fix ===" -ForegroundColor Cyan

    $targetExe = Resolve-Transformers2Exe -Candidate $ExePath -AllowDialog (-not $NonInteractive)
    $backupExe = "$targetExe.bak"
    Write-Host "Target executable: $targetExe"

    if ($Restore) {
        if (-not (Test-Path -LiteralPath $backupExe -PathType Leaf)) {
            throw "Backup file not found: $backupExe"
        }
        Copy-Item -LiteralPath $backupExe -Destination $targetExe -Force
        Write-Host "[OK] Restored original Transformers2.exe from $backupExe" -ForegroundColor Green
        exit 0
    }

    [byte[]]$bytes = [System.IO.File]::ReadAllBytes($targetExe)

    # Signature starting at `call eax` (0x004f4a42) inside sub_4F4A20
    [byte[]]$unpatchedSig = @(
        0xFF, 0xD0,                         # call eax (IWbemClassObject::Get)
        0x85, 0xC0, 0x0F, 0x9D, 0xC0,       # test eax, eax; setge al
        0x84, 0xC0, 0x75, 0x08,             # test al, al; jne +8
        0x32, 0xC0, 0x83, 0xC4, 0x14,       # xor al, al; add esp, 0x14
        0xC2, 0x08, 0x00,                   # ret 8
        0x8B, 0x4C, 0x24, 0x08              # mov ecx, [esp+8]
    )

    [byte[]]$patchedSig = @(
        0xFF, 0xD0,                         # call eax
        0x85, 0xC0, 0x78, 0x05,             # test eax, eax; js fail
        0xEB, 0xC8, 0x90, 0x90, 0x90,       # jmp cave; nop x3
        0x32, 0xC0, 0x83, 0xC4, 0x14,       # xor al, al; add esp, 0x14
        0xC2, 0x08, 0x00,                   # ret 8
        0xE3, 0xF6, 0x90, 0x90              # jecxz fail; nop x2
    )

    $alreadyPatched = Find-BytePattern -Buffer $bytes -Pattern $patchedSig
    if ($alreadyPatched.Length -eq 1) {
        Write-Host "[OK] Transformers2.exe is already patched (offset 0x$($alreadyPatched[0].ToString('X6')))." -ForegroundColor Green
        Clear-StaleLockFile
        exit 0
    }

    $hits = Find-BytePattern -Buffer $bytes -Pattern $unpatchedSig
    if ($hits.Length -eq 0) {
        throw "Could not find the expected WMI signature in Transformers2.exe. Make sure you are patching an unpacked/No-DVD v1.0 executable."
    }
    if ($hits.Length -gt 1) {
        throw "Found multiple ($($hits.Length)) signature matches; aborting to avoid patching an unexpected location."
    }

    $callOffset = $hits[0]
    $caveOffset = $callOffset - 0x30   # 13 bytes of 0xCC alignment padding at 0x004f4a12
    $checkOffset = $callOffset + 0x02  # 0x004f4a44
    $bstrOffset = $callOffset + 0x13   # 0x004f4a55

    # Verify the 13 bytes at $caveOffset are unused 0xCC padding
    for ($i = 0; $i -lt 13; $i++) {
        if ($bytes[$caveOffset + $i] -ne 0xCC) {
            throw ("Expected 0xCC compiler padding at offset 0x{0:X6}, found 0x{1:X2}. Aborting." -f ($caveOffset + $i), $bytes[$caveOffset + $i])
        }
    }

    if (-not (Test-Path -LiteralPath $backupExe -PathType Leaf)) {
        Copy-Item -LiteralPath $targetExe -Destination $backupExe
        Write-Host "[OK] Created backup: $backupExe" -ForegroundColor Green
    } else {
        Write-Host "[INFO] Backup already exists: $backupExe" -ForegroundColor DarkGray
    }

    # 1) Alignment cave: cmp word ptr [esp], 8; jne fail; mov ecx, [esp+8]; jmp bstr_check
    [byte[]]$caveBytes = @(0x66, 0x83, 0x3C, 0x24, 0x08, 0x75, 0x34, 0x8B, 0x4C, 0x24, 0x08, 0xEB, 0x36)
    [Array]::Copy($caveBytes, 0, $bytes, $caveOffset, $caveBytes.Length)

    # 2) HRESULT check + jump to cave
    [byte[]]$checkBytes = @(0x85, 0xC0, 0x78, 0x05, 0xEB, 0xC8, 0x90, 0x90, 0x90)
    [Array]::Copy($checkBytes, 0, $bytes, $checkOffset, $checkBytes.Length)

    # 3) NULL pointer guard on var.bstrVal
    [byte[]]$bstrBytes = @(0xE3, 0xF6, 0x90, 0x90)
    [Array]::Copy($bstrBytes, 0, $bytes, $bstrOffset, $bstrBytes.Length)

    # 4) Recalculate PE header checksum
    $e_lfanew = [BitConverter]::ToInt32($bytes, 0x3C)
    $checksumOffset = $e_lfanew + 24 + 64
    [uint32]$oldSum = 0
    [uint32]$newSum = 0
    [void][PeChecksum]::CheckSumMappedFile($bytes, [uint32]$bytes.Length, [ref]$oldSum, [ref]$newSum)
    if ($newSum -ne 0) {
        $sumBytes = [BitConverter]::GetBytes($newSum)
        [Array]::Copy($sumBytes, 0, $bytes, $checksumOffset, 4)
    }

    [System.IO.File]::WriteAllBytes($targetExe, $bytes)
    Write-Host ("[OK] Patched Transformers2.exe successfully (offset 0x{0:X6}, PE CheckSum 0x{1:X8} -> 0x{2:X8})." -f $callOffset, $oldSum, $newSum) -ForegroundColor Green

    Clear-StaleLockFile
    Write-Host "`nDone! You can now launch Transformers2.exe." -ForegroundColor Cyan
} catch {
    Write-Host "`n[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NonInteractive) {
        Write-Host "`nPress any key to exit..."
        [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    }
    exit 1
}

if (-not $NonInteractive) {
    Write-Host "`nPress any key to exit..."
    [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}
