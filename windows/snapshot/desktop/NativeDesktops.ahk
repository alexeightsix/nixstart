#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook True

desktopDll := A_ScriptDir "\VirtualDesktopAccessor.dll"
desktopModule := DllCall("LoadLibraryW", "Str", desktopDll, "Ptr")
if !desktopModule
    throw OSError()

desktopRules := Map()
desktopRules.CaseSense := "Off"
desktopRules.Set(
    "TONEX.exe", 1,
    "Ableton Live 12 Suite.exe", 0,
    "rexapp.exe", 1,
    "chrome.exe", 2,
    "firefox.exe", 2,
    "ChatGPT.exe", 3,
    "claude.exe", 3,
    "Obsidian.exe", 5,
    "Zoom.exe", 6,
    "SystemSettings.exe", 9,
    "SndVol.exe", 9,
    "Focusrite Control.exe", 9,
    "Focusrite Control 2.exe", 9,
    "fsquirt.exe", 9
)

SetTimer RouteAppWindows, 750
RouteAppWindows()

RouteAppWindows() {
    global desktopDll, desktopRules
    count := DllCall(desktopDll "\GetDesktopCount", "Int")
    if count < 1
        return
    DetectHiddenWindows true
    for hwnd in WinGetList() {
        if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
            continue
        try {
            exe := WinGetProcessName(hwnd)
            if desktopRules.Has(exe) {
                target := desktopRules[exe]
            } else if exe = "ApplicationFrameHost.exe" && WinGetTitle(hwnd) = "Settings" {
                target := 9
            } else if (exe = "rundll32.exe" || exe = "control.exe") && WinGetTitle(hwnd) = "Sound" {
                target := 9
            } else if exe = "msedge.exe" && WinGetTitle(hwnd) = "MPK Pad Editor" {
                target := 0   ; MPK Pad Editor lives with Ableton
            } else {
                continue
            }
            if target >= count || !WinGetTitle(hwnd)
                continue
            current := DllCall(desktopDll "\GetWindowDesktopNumber", "Ptr", hwnd, "Int")
            if current >= 0 && current != target {
                DllCall(desktopDll "\MoveWindowToDesktopNumber", "Ptr", hwnd, "Int", target, "Int")
                ; The editor is opened on purpose: follow it to Live's desktop.
                if exe = "msedge.exe" {
                    DllCall(desktopDll "\GoToDesktopNumber", "Int", target, "Int")
                    ; Windows refocuses that desktop's last window (Live) shortly
                    ; after the switch, so keep bringing the editor forward.
                    Loop 15 {
                        Sleep 100
                        try WinActivate hwnd
                        if A_Index > 4 && WinActive(hwnd)
                            break
                    }
                }
            }
            ; Keep Live's main window maximized (plug-in and dialog windows have
            ; other titles; a minimized window is left alone).
            if exe = "Ableton Live 12 Suite.exe" && InStr(WinGetTitle(hwnd), "Ableton Live 12 Suite")
                && WinGetMinMax(hwnd) = 0
                WinMaximize hwnd
        } catch {
            ; A window may close between enumeration and inspection, or belong
            ; to an elevated process (e.g. an installer) we can't query.
        }
    }
}

; Taskbar: auto-hidden on desktops 1 (Ableton) and 2 (Rex), always visible on the others.
; Polling catches every way of switching (Win+number, Ctrl+Win+arrows, Task View).
SetTimer UpdateTaskbar, 150
OnMessage DllCall("RegisterWindowMessageW", "Str", "TaskbarCreated", "UInt"), (*) => UpdateTaskbar(true)
UpdateTaskbar()

UpdateTaskbar(force := false) {
    global desktopDll
    static lastHide := -1
    desktop := DllCall(desktopDll "\GetCurrentDesktopNumber", "Int")
    if desktop < 0
        return
    hide := desktop = 0 || desktop = 1
    if hide = lastHide && !force
        return
    data := Buffer(A_PtrSize = 8 ? 48 : 36, 0)   ; APPBARDATA
    NumPut "UInt", data.Size, data
    NumPut "Ptr", hide ? 1 : 2, data, data.Size - A_PtrSize   ; ABS_AUTOHIDE : ABS_ALWAYSONTOP
    DllCall("shell32\SHAppBarMessage", "UInt", 10, "Ptr", data, "Ptr")   ; ABM_SETSTATE
    lastHide := hide
}

SwitchDesktop(index) {
    global desktopDll
    count := DllCall(desktopDll "\GetDesktopCount", "Int")
    if index >= count
        return
    DllCall(desktopDll "\GoToDesktopNumber", "Int", index, "Int")
    ; Windows can leave keyboard focus on a window from the previous desktop,
    ; so the next key press lands there. Hand focus to the new desktop.
    Sleep 60
    FocusTopWindowOnDesktop(index)
}

FocusTopWindowOnDesktop(index) {
    global desktopDll
    for hwnd in WinGetList() {  ; top-level windows in z-order, topmost first
        try {
            if !WinGetTitle(hwnd) || WinGetMinMax(hwnd) = -1
                continue
            if WinGetExStyle(hwnd) & 0x80  ; WS_EX_TOOLWINDOW
                continue
            cls := WinGetClass(hwnd)
            if cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd"
                || cls = "Shell_SecondaryTrayWnd"
                continue
            if DllCall(desktopDll "\GetWindowDesktopNumber", "Ptr", hwnd, "Int") != index
                continue
            WinActivate hwnd
            return
        }
    }
    ; Nothing open on that desktop: focus the desktop itself.
    try WinActivate "ahk_class Progman"
}

#1::SwitchDesktop(0)
#2::SwitchDesktop(1)
#3::SwitchDesktop(2)
#4::SwitchDesktop(3)
#5::SwitchDesktop(4)
#6::SwitchDesktop(5)
#7::SwitchDesktop(6)
#8::SwitchDesktop(7)
#9::SwitchDesktop(8)
#0::SwitchDesktop(9)
#a::SwitchDesktop(3)   ; Win+A = desktop 4 (Claude); replaces Quick Settings


; Keep Win available as a modifier and suppress Start on a bare Win press.
~LWin::SendEvent "{Blind}{vkE8}"
~RWin::SendEvent "{Blind}{vkE8}"

; Win+Q closes the focused window, replacing Windows Search. Ctrl+Q is left to the apps.
; WM_CLOSE goes to the top-level owner, so a focused plug-in or dialog window closes
; its app (e.g. Live) and the app can still ask to save. The desktop and taskbar
; are skipped so this can never raise the Shut Down Windows dialog.
#q::QuitActiveApp()

QuitActiveApp() {
    hwnd := WinExist("A")
    if !hwnd
        return
    root := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 3, "Ptr") ; GA_ROOTOWNER
    if root
        hwnd := root
    try {
        cls := WinGetClass(hwnd)
        if cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd"
            || cls = "Shell_SecondaryTrayWnd" || cls = "Windows.UI.Core.CoreWindow"
            return
        WinClose hwnd
    }
}

; Intercept the Windows Feedback Hub shortcut and open File Pilot on the second press.
#f::return
#f up::{
    static firstPress := 0
    if firstPress && A_TickCount - firstPress <= 650 {
        firstPress := 0
        KeyWait "LWin"
        KeyWait "RWin"
        OpenFilePilot()
        return
    }
    firstPress := A_TickCount
}

:*?CX: ff::OpenFilePilot()

OpenFilePilot() {
    global desktopDll

    executable := EnvGet("LOCALAPPDATA") "\Voidstar\FilePilot\FPilot.exe"
    desktop := DllCall(desktopDll "\GetCurrentDesktopNumber", "Int")
    if ActivateFilePilot(desktop)
        return

    Run '"' executable '"', EnvGet("USERPROFILE")
    deadline := A_TickCount + 5000
    while A_TickCount < deadline {
        if ActivateFilePilot(desktop)
            return
        Sleep 100
    }
}

ActivateFilePilot(desktop) {
    global desktopDll
    for hwnd in WinGetList("ahk_exe FPilot.exe") {
        try {
            if !WinGetTitle(hwnd) || !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
                continue
            if desktop >= 0 && DllCall(desktopDll "\GetWindowDesktopNumber", "Ptr", hwnd, "Int") != desktop
                continue
            WinActivate "ahk_id " hwnd
            return true
        } catch TargetError {
            ; File Pilot may replace its startup window before activation.
        }
    }
    return false
}
