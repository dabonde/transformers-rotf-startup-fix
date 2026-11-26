# Transformers: Revenge of the Fallen (PC) — Startup Crash Fix (`MSVCR80.dll` / `0xc000000d`)

Fixes the silent startup crash in **Transformers: Revenge of the Fallen** (`Transformers2.exe`) on Windows 10/11 caused by **Virtual Display Drivers** (Sunshine/Apollo, Parsec, Meta Quest Link, Virtual Desktop, spacedesk, USB/handheld virtual monitors, etc.).

> **Tested Version:** Built and verified against the **`Repack by ElAmigos`** version (`Transformers2.exe` v1.0.0.0, `12,933,489` bytes, PE timestamp `0x4a1daaf3`) available on [MyAbandonware](https://www.myabandonware.com/game/transformers-revenge-of-the-fallen-fjl), both vanilla and with the `TransformersRotF` Ultrawide/Resolution mod. `Patch-Transformers2.ps1` dynamically searches for the exact unpatched x86 byte signature before modifying anything, so it will safely refuse to patch an incompatible or DRM-packed executable.

---

## Symptoms

* Double-clicking `Transformers2.exe` (or clicking *Play* in `Launcher.exe`) shows a brief loading cursor for ~1 second, then **nothing happens**—no window, no error dialog.
* Happens both **vanilla** and with the **Ultrawide / Resolution / FPS Unlock mod** (`TransformersRotF`).
* Compatibility modes (Windows XP/Vista/7), Administrator rights, DirectPlay, and reinstalling Visual C++ 2005 Redistributables do **not** fix it.
* **Windows Event Viewer** (`Windows Logs -> Application`) logs an Application Error (`Event ID 1000`):
  ```text
  Faulting application name: Transformers2.exe, version: 1.0.0.0, time stamp: 0x4a1daaf3
  Faulting module name: MSVCR80.dll, version: 8.0.50727.9680
  Exception code: 0xc000000d
  Fault offset: 0x00014ba1
  ```

---

## Root Cause

During engine initialization (`0x004f4bb0`), Beenox's hardware detection queries Windows WMI (`Win32_VideoController`) and inspects the **first** display adapter returned, reading `AdapterRAM`, `Caption`, `Description`, and `VideoProcessor`.

When a **Virtual Display Driver** (such as `ROOT\DISPLAY\0000` from Apollo/Sunshine, Parsec Virtual Display Adapter, or Meta Virtual Monitor) is enumerated ahead of your physical GPU, its `VideoProcessor` property in WMI is `NULL`.

1. `IWbemClassObject::Get(L"VideoProcessor", 0, &var, 0, 0)` returns **`S_OK` (`0`)**, with `var.vt = VT_NULL (1)` and `var.bstrVal = 0x00000000`.
2. Beenox's WMI string helper (`0x004f4a20`) only checks `SUCCEEDED(hr)` and **never checks that the returned `VARIANT` is a non-null `VT_BSTR` (`8`)**.
3. It passes `src = NULL` directly to `MSVCR80.dll!wcscpy_s(dst, 0x200, NULL)`.
4. Visual C++ 2005's C runtime triggers its invalid parameter handler (`_invalid_parameter_noinfo` at `MSVCR80.dll+0x14ba1`), terminating the process immediately with `0xc000000d` (`STATUS_INVALID_PARAMETER`).

---

## How to Apply the Fix

Choose **any one** of the options below.

### Option 1: One-Click Patcher (Works with or without mods)

No Python, hex editor, or third-party tools required (uses built-in Windows PowerShell):

1. Download this repository (or `Apply-Fix.bat` + `Patch-Transformers2.ps1`).
2. Double-click **`Apply-Fix.bat`** (you can place both files in your game folder next to `Transformers2.exe`, or run it from anywhere—it will auto-detect the install path from the registry or prompt you to pick `Transformers2.exe`).

What the patcher does:
* Creates a backup of your original executable at `Transformers2.exe.bak`.
* Verifies the exact unpatched x86 byte signature before modifying anything.
* Patches 26 bytes in `0x004f4a12..0x004f4a58` to validate `var.vt == VT_BSTR` and `var.bstrVal != NULL` before calling `wcscpy_s`.
* Recalculates the PE header checksum via `imagehlp.dll`.
* Removes any leftover `%APPDATA%\Activision\Transformers2\__LOCK__` crash marker.

To undo the patch and restore `Transformers2.exe.bak`:
```powershell
powershell -ExecutionPolicy Bypass -File .\Patch-Transformers2.ps1 -Restore
```

---

### Option 2: `TransformersRotF` Mod `.patch` Snippet (No `.exe` modification)

If you use the [Ultrawide Fix + FPS Unlock (`TransformersRotF`)](https://community.pcgamingwiki.com/files/file/2430-transformers-revenge-of-the-fallen-ultrawide-fix-fps-unlock/) mod (`binkw32.dll` + `patches\Transformers-RotF.patch`), its `SystemPack` loader runs before `WinMain`, so it can patch the bug in memory at launch without modifying `Transformers2.exe` on disk:

* Copy [`mod-patch/VirtualDisplayWmiFix.patch`](./mod-patch/VirtualDisplayWmiFix.patch) into your game's `patches\` folder alongside `Transformers-RotF.patch` (or paste its `#patch` block inside `Transformers-RotF.patch` right before `#/engine`).

---

### Option 3: Manual Hex Edit

1. Back up `Transformers2.exe` to `Transformers2.exe.bak`.
2. Open `Transformers2.exe` in a hex editor (such as HxD) and apply these three byte replacements:

| File Offset | Virtual Address | Original Bytes | Patched Bytes |
| :--- | :--- | :--- | :--- |
| `0x0F3E12` | `0x004F4A12` | `CC CC CC CC CC CC CC CC CC CC CC CC CC` | `66 83 3C 24 08 75 34 8B 4C 24 08 EB 36` |
| `0x0F3E44` | `0x004F4A44` | `85 C0 0F 9D C0 84 C0 75 08` | `85 C0 78 05 EB C8 90 90 90` |
| `0x0F3E55` | `0x004F4A55` | `8B 4C 24 08` | `E3 F6 90 90` |

---

### Option 4: Workaround Without Touching Any Files

Open **Device Manager -> Display adapters** and temporarily disable any **Virtual Display Driver** (Parsec Virtual Display, Virtual Display Driver, Meta Virtual Monitor, etc.) while playing.

---

## Technical Details (x86 Disassembly Diff)

### Original (`0x004F4A42` – `0x004F4A72`)

```x86asm
004f4a42: ff d0                 call eax                    ; hr = pObj->Get(wszPropName, 0, &var, 0, 0)
004f4a44: 85 c0                 test eax, eax               ; SUCCEEDED(hr)?
004f4a46: 0f 9d c0              setge al
004f4a49: 84 c0                 test al, al
004f4a4b: 75 08                 jne  0x004f4a55             ; BUG: assumes var.bstrVal is non-null!
004f4a4d: 32 c0                 xor  al, al                 ; return false
004f4a4f: 83 c4 14              add  esp, 0x14
004f4a52: c2 08 00              ret  8

004f4a55: 8b 4c 24 08           mov  ecx, [esp+8]           ; ecx = var.bstrVal (NULL when var.vt == VT_NULL)
004f4a59: 8b 54 24 1c           mov  edx, [esp+0x1c]        ; edx = dst
004f4a5d: 51                    push ecx                    ; src = NULL -> crashes in wcscpy_s!
004f4a5e: 68 00 02 00 00        push 0x200
004f4a63: 52                    push edx
004f4a64: ff 15 4c b3 ae 00     call dword ptr [wcscpy_s]
```

### Patched (using 13 bytes of `0xCC` compiler alignment padding at `0x004F4A12`)

```x86asm
; Alignment cave right above 0x004f4a20:
004f4a12: 66 83 3c 24 08        cmp  word ptr [esp], 8      ; var.vt == VT_BSTR (8)?
004f4a17: 75 34                 jne  0x004f4a4d             ; if not a BSTR, return false
004f4a19: 8b 4c 24 08           mov  ecx, [esp+8]           ; ecx = var.bstrVal
004f4a1d: eb 36                 jmp  0x004f4a55             ; resume in function

; Inside 0x004f4a20 after IWbemClassObject::Get:
004f4a44: 85 c0                 test eax, eax               ; FAILED(hr) (hr < 0)?
004f4a46: 78 05                 js   0x004f4a4d             ; if failed, return false
004f4a48: eb c8                 jmp  0x004f4a12             ; jump to VARIANT check
004f4a4a: 90 90 90              nop  (x3)

004f4a4d: 32 c0                 xor  al, al                 ; unchanged fail path (also jumped to by 0x004f4a27)
004f4a4f: 83 c4 14              add  esp, 0x14
004f4a52: c2 08 00              ret  8

004f4a55: e3 f6                 jecxz 0x004f4a4d            ; if var.bstrVal == NULL, return false
004f4a57: 90 90                 nop  (x2)
; falls through into 0x004f4a59 -> wcscpy_s(dst, 0x200, var.bstrVal)
```

All three callers of `0x004f4a20` (`0x004f4c4c`, `0x004f4ca4`, `0x004f4cf6`) pre-zero their destination wide-string buffer and check `test al, al; je skip`, so returning `false` on `VT_NULL` lets engine initialization proceed cleanly.

---

## AI Assistance Note

This fix was investigated, reverse-engineered, and packaged with AI assistance—analyzing Windows crash minidumps (`.dmp`), disassembling the WMI GPU detection routine in `Transformers2.exe`, crafting the 26-byte x86 null-check patch, and generating the patcher scripts. All changes were tested and verified against the live game before publishing.

---

## License

[MIT](./LICENSE)
