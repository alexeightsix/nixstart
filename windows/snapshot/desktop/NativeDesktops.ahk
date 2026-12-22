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

; One app per desktop that is always there: opened when this script starts and
; whenever the desktop is visited, brought to the front by Win+number, and kept
; maximized. Closed, it stays closed until the next visit.
homeApps := Map(
    1, EnvGet("LOCALAPPDATA") "\Superlogical\Rex\rexapp.exe",
    2, A_ProgramFiles "\Mozilla Firefox\firefox.exe",
    5, EnvGet("LOCALAPPDATA") "\Programs\Obsidian\Obsidian.exe"
)
homeLaunched := Map()   ; when each was last started
focusRequest := 0       ; the latest Win+number; older ones stop waiting for a window

; The TV is desktop 8. Windows switches every screen together, so windows on the
; TV are pinned to all desktops instead: the TV keeps showing them while the main
; screen changes desktops. Only while the displays are extended.
tvModel := "GSM81CD"   ; the LG TV's ID in EnumDisplayDevices
tvPinned := Map()      ; windows pinned here
tvYouTube := 0         ; the YouTube window on the TV
tvOpened := 0          ; the same, if opened here: only that one is closed again
tvOpening := false     ; leave Firefox alone while that window is on its way

SetTimer OpenHomeApps, -5000   ; after Windows has started its own sign-in apps

SetTimer RouteAppWindows, 750
RouteAppWindows()

RouteAppWindows() {
    global desktopDll, desktopRules
    count := DllCall(desktopDll "\GetDesktopCount", "Int")
    if count < 1
        return
    DetectHiddenWindows true
    tv := TvScreen()
    for hwnd in WinGetList() {
        if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
            continue
        try {
            exe := WinGetProcessName(hwnd)
            if tvOpening && exe = "firefox.exe"
                continue
            if KeepOnTv(hwnd, tv, exe)
                continue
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
            if IsHomeApp(exe) && WinGetMinMax(hwnd) = 0 && IsMainWindow(hwnd) && OnCurrentDesktop(hwnd)
                WinMaximize hwnd   ; current desktop only, as this also activates
        } catch {
            ; A window may close between enumeration and inspection, or belong
            ; to an elevated process (e.g. an installer) we can't query.
        }
    }
}

; Nothing would unpin them later. After a reload the new instance pins them again.
OnExit UnpinTvWindows
UnpinTvWindows(*) {
    global desktopDll, tvPinned
    for hwnd in tvPinned
        DllCall(desktopDll "\UnPinWindow", "Ptr", hwnd, "Int")
}

; The TV's monitor handle, or 0 when it is off the desktop or mirrored.
TvScreen() {
    global tvModel
    Loop MonitorGetCount() {
        display := MonitorGetName(A_Index), found := false, other := false, i := 0
        device := Buffer(840, 0)   ; DISPLAY_DEVICEW
        NumPut "UInt", 840, device
        while DllCall("EnumDisplayDevicesW", "Str", display, "UInt", i++, "Ptr", device, "UInt", 0) {
            if !(NumGet(device, 324, "UInt") & 1)   ; not active
                continue
            if InStr(StrGet(device.Ptr + 328, 128, "UTF-16"), tvModel)
                found := true
            else
                other := true
        }
        if found && !other {
            MonitorGet A_Index, &left, &top, &right, &bottom
            point := ((left + right) // 2 & 0xFFFFFFFF) | ((top + bottom) // 2 << 32)
            return DllCall("MonitorFromPoint", "Int64", point, "UInt", 0, "Ptr")
        }
    }
    return 0
}

IsOnTv(hwnd, tv) => tv && DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 0, "Ptr") = tv

; Pins a window on the TV to all desktops and unpins it once it has left. True if
; it belongs to the TV, so that the per-desktop rules leave it alone.
KeepOnTv(hwnd, tv, exe) {
    global desktopDll, homeApps, homeLaunched, tvPinned, tvYouTube
    if WinGetMinMax(hwnd) = -1
        return tvPinned.Has(hwnd)
    if !IsOnTv(hwnd, tv) {
        if tvPinned.Has(hwnd) {
            tvPinned.Delete(hwnd)
            DllCall(desktopDll "\UnPinWindow", "Ptr", hwnd, "Int")
        }
        return false
    }
    if tvPinned.Has(hwnd)
        return true
    cls := WinGetClass(hwnd)
    if !WinGetTitle(hwnd) || (WinGetExStyle(hwnd) & 0x80) || cls = "Progman" || cls = "WorkerW"
        || cls = "Shell_SecondaryTrayWnd" || cls = "Windows.UI.Core.CoreWindow"
        return false
    ; Firefox opens new windows next to its last one, which may be on the TV.
    ; One just started for its own desktop goes back to the main screen.
    for index, path in homeApps {
        if path ~= "i)\\\Q" exe "\E$" && hwnd != tvYouTube
            && homeLaunched.Has(index) && A_TickCount - homeLaunched[index] < 15000 {
            MoveToScreen(hwnd, MonitorGetPrimary())
            return false
        }
    }
    if DllCall(desktopDll "\PinWindow", "Ptr", hwnd, "Int") >= 0
        tvPinned[hwnd] := true
    return true
}

MoveToScreen(hwnd, monitor) {
    MonitorGetWorkArea monitor, &left, &top, &right, &bottom
    WinRestore hwnd
    Loop 2   ; the first move may change the window's scaling, and so its size
        WinMove left + 40, top + 40, right - left - 80, bottom - top - 80, hwnd
    WinMaximize hwnd
}

TvMonitorIndex(tv) {
    Loop MonitorGetCount() {
        MonitorGet A_Index, &left, &top, &right, &bottom
        point := ((left + right) // 2 & 0xFFFFFFFF) | ((top + bottom) // 2 << 32)
        if DllCall("MonitorFromPoint", "Int64", point, "UInt", 0, "Ptr") = tv
            return A_Index
    }
    return 0
}

; Win+T: turns the TV on, switches it to HDMI 2, extends the displays and puts
; YouTube on it; or turns it off and closes the YouTube window it opened.
ToggleTv() {
    global tvOpened
    static busy := false
    if busy
        return
    busy := true
    try {
        result := RunWait('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' EnvGet("USERPROFILE") '\Scripts\tv.ps1" toggle', , "Hide")
        if result = 2 {
            DetectHiddenWindows true
            if tvOpened && WinExist(tvOpened) && InStr(WinGetTitle(tvOpened), "YouTube")
                WinClose tvOpened
            tvOpened := 0
        } else if result = 0 {
            if !TvScreen()
                DllCall("SetDisplayConfig", "UInt", 0, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt", 0x84)   ; SDC_APPLY | SDC_TOPOLOGY_EXTEND; DisplaySwitch.exe ignores /extend on build 26300
            deadline := A_TickCount + 15000
            while !TvScreen() && A_TickCount < deadline
                Sleep 250
            ShowYouTubeOnTv()
        } else {
            TrayTip "The TV did not respond. Is it plugged in and on the network?", "TV"
        }
    } finally {
        busy := false
    }
}

; The YouTube window, also after this script was reloaded; 0 if closed.
FindTvYouTube() {
    global tvYouTube
    DetectHiddenWindows true
    if tvYouTube && WinExist(tvYouTube)
        return tvYouTube
    tvYouTube := 0
    if tv := TvScreen() {
        for hwnd in WinGetList("ahk_exe firefox.exe") {
            try {
                if DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && IsOnTv(hwnd, tv) && InStr(WinGetTitle(hwnd), "YouTube")
                    return tvYouTube := hwnd
            }
        }
    }
    return 0
}

ShowYouTubeOnTv() {
    global desktopDll, tvYouTube, tvOpened, tvPinned, tvOpening
    if !(tv := TvScreen())
        return
    DetectHiddenWindows true
    if FindTvYouTube() {
        if !IsOnTv(tvYouTube, tv)
            MoveToScreen(tvYouTube, TvMonitorIndex(tv))
        WinActivate tvYouTube
        return
    }
    before := Map()
    for hwnd in WinGetList("ahk_exe firefox.exe")
        before[hwnd] := true
    tvOpening := true
    try {
        Run '"' A_ProgramFiles '\Mozilla Firefox\firefox.exe" -new-window https://www.youtube.com/', EnvGet("USERPROFILE")
        deadline := A_TickCount + 20000, opened := 0
        while !opened && A_TickCount < deadline {
            Sleep 100
            for hwnd in WinGetList("ahk_exe firefox.exe") {
                try {
                    if !before.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
                        && InStr(WinGetTitle(hwnd), "YouTube")
                        opened := hwnd
                }
            }
        }
        if !opened
            return
        tvYouTube := tvOpened := opened
        MoveToScreen(opened, TvMonitorIndex(tv))
        if DllCall(desktopDll "\PinWindow", "Ptr", opened, "Int") >= 0
            tvPinned[opened] := true
        WinActivate opened
    } finally {
        tvOpening := false
    }
}

; Focuses the TV's topmost window. False if there is none.
FocusTv() {
    global tvPinned, focusRequest
    if !(tv := TvScreen())
        return false
    focusRequest++
    for hwnd in WinGetList() {
        try {
            if tvPinned.Has(hwnd) && WinGetMinMax(hwnd) != -1 && IsOnTv(hwnd, tv) {
                WinActivate hwnd
                return true
            }
        }
    }
    return false
}

IsHomeApp(exe) {
    global homeApps
    for , path in homeApps {
        if path ~= "i)\\\Q" exe "\E$"
            return true
    }
    return false
}

; Not a dialog (owned, or no maximize button), F11 full screen (no sizing
; border) or Firefox's video pop-out.
IsMainWindow(hwnd) {
    style := WinGetStyle(hwnd)
    title := WinGetTitle(hwnd)
    return (style & 0x10000) && (style & 0x40000)   ; WS_MAXIMIZEBOX, WS_THICKFRAME
        && !DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr")   ; GW_OWNER
        && title && title != "Picture-in-Picture"
}

OnCurrentDesktop(hwnd) {
    global desktopDll
    return DllCall(desktopDll "\GetWindowDesktopNumber", "Ptr", hwnd, "Int")
        = DllCall(desktopDll "\GetCurrentDesktopNumber", "Int")
}

; The app's topmost real window on any desktop, or 0. In F11 full screen it has
; no sizing border, so only visibility, a title and no owner are required.
HomeWindow(index) {
    global homeApps, tvPinned, tvYouTube
    SplitPath homeApps[index], &exe
    DetectHiddenWindows true   ; windows on other desktops count as hidden
    for hwnd in WinGetList("ahk_exe " exe) {
        try {
            if DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && WinGetTitle(hwnd)
                && WinGetTitle(hwnd) != "Picture-in-Picture"
                && hwnd != tvYouTube && !tvPinned.Has(hwnd)   ; those are on the TV
                && !DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr")
                return hwnd
        }
    }
    return 0
}

; Opens the desktop's app unless it has a window. True if it was launched.
OpenHomeApp(index) {
    global homeApps, homeLaunched
    if !homeApps.Has(index) || HomeWindow(index)
        return false
    ; It may still be starting from a moment ago.
    if homeLaunched.Has(index) && A_TickCount - homeLaunched[index] < 15000
        return false
    homeLaunched[index] := A_TickCount
    try Run '"' homeApps[index] '"', EnvGet("USERPROFILE")
    return true
}

OpenHomeApps() {
    global homeApps
    for index in homeApps
        OpenHomeApp(index)
}

; Opens the app if needed and gives it focus once its window is there, unless
; you have moved to another desktop by then.
ShowHomeApp(index) {
    global desktopDll, focusRequest
    request := ++focusRequest
    OpenHomeApp(index)
    deadline := A_TickCount + 10000
    SetTimer Focus, 100
    Focus()
    Focus() {
        hwnd := 0
        if DllCall(desktopDll "\GetCurrentDesktopNumber", "Int") != index || A_TickCount > deadline
            || request != focusRequest {
            SetTimer Focus, 0
            return
        }
        try {
            hwnd := HomeWindow(index)
            if hwnd && OnCurrentDesktop(hwnd) {
                SetTimer Focus, 0
                WinActivate hwnd
            }
        }
    }
}

; Taskbar: auto-hidden on desktops 1 (Ableton), 2 (Rex) and 6 (Obsidian), always visible on the others.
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
    ; However the desktop was reached. Focus is left alone here, so picking
    ; another window from the taskbar or Task View still works.
    static lastDesktop := -1
    if desktop != lastDesktop {
        if lastDesktop >= 0
            OpenHomeApp(desktop)
        lastDesktop := desktop
    }
    hide := desktop = 0 || desktop = 1 || desktop = 5
    if hide = lastHide && !force
        return
    data := Buffer(A_PtrSize = 8 ? 48 : 36, 0)   ; APPBARDATA
    NumPut "UInt", data.Size, data
    NumPut "Ptr", hide ? 1 : 2, data, data.Size - A_PtrSize   ; ABS_AUTOHIDE : ABS_ALWAYSONTOP
    DllCall("shell32\SHAppBarMessage", "UInt", 10, "Ptr", data, "Ptr")   ; ABM_SETSTATE
    lastHide := hide
}

SwitchDesktop(index) {
    global desktopDll, homeApps
    count := DllCall(desktopDll "\GetDesktopCount", "Int")
    if index >= count
        return
    DllCall(desktopDll "\GoToDesktopNumber", "Int", index, "Int")
    ; Windows can leave keyboard focus on a window from the previous desktop,
    ; so the next key press lands there. Hand focus to the new desktop.
    Sleep 60
    if homeApps.Has(index)
        ShowHomeApp(index)
    else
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
#8::FocusTv() || SwitchDesktop(7)   ; the TV while it has a window
#9::SwitchDesktop(8)
#0::SwitchDesktop(9)
#a::SwitchDesktop(3)   ; Win+A = desktop 4 (Claude); replaces Quick Settings


; Win+T turns the LG TV on, with YouTube, or off (replaces cycling through the taskbar).
#t::ToggleTv()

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
