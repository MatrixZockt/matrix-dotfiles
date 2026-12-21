pragma ComponentBehavior: Bound
import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.utils
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Scope {
    id: root

    function dismiss() {
        GlobalStates.regionSelectorOpen = false
    }

    property var action: RegionSelection.SnipAction.Copy
    property var selectionMode: RegionSelection.SelectionMode.RectCorners
    
    // ── Real screens only (2026-12-14) ────────────────────────────────────
    //
    // The pointer can now leave the panel at the left and right edge: two
    // thin headless outputs (HEADLESS-L, HEADLESS-R, see
    // custom/pointer-edges.lua) make the layout wider than the screen.
    //
    // This surface used to be built for EVERY screen, so a snip also put a
    // selector on those strips. Dragging past the panel edge then handed the
    // pointer to the strip's own selector, which had seen no press of its
    // own: the next press it got was a zero-size selection, and the whole
    // snip closed by itself -- "the snapshot fires without a click"
    // (measured: the shell log said "Invalid region size, skipping snip").
    //
    // A strip is not a screen anyone can snip. Leaving it out keeps the
    // pointer on the panel's own selector for the whole drag, so the region
    // stops at the screen edge and only a real click confirms it.
    readonly property var realScreens: Quickshell.screens.filter(s => !String(s.name).startsWith("HEADLESS"))

    Variants {
        model: root.realScreens
        delegate: Loader {
            id: regionSelectorLoader
            required property var modelData
            active: GlobalStates.regionSelectorOpen

            sourceComponent: RegionSelection {
                screen: regionSelectorLoader.modelData
                onDismiss: root.dismiss()
                action: root.action
                selectionMode: root.selectionMode
            }
        }
    }

    // ── No monitor removal while snipping (2026-12-21) ───────────────────
    //
    // The 2026-12-18 cursor lock removed HEADLESS-L/R before opening the
    // selector and recreated them on close. Removing outputs made Hyprland
    // change the monitor layout under a running Quickshell: its screen objects
    // went dangling (log: "attempted to use dangling screen object"), the
    // selector's surface lost its screen, and the selection box disappeared
    // while dragging/resizing it. The selector now opens directly, with the
    // strips left in place; the 2026-12-14 release-outside guard in
    // RegionSelection.qml keeps a pointer that crosses the edge from freezing
    // the box.
    function openSelector(newAction, newSelectionMode) {
        if (GlobalStates.regionSelectorOpen) return
        root.action = newAction
        root.selectionMode = newSelectionMode
        GlobalStates.regionSelectorOpen = true
    }

    function screenshot() {
        root.openSelector(RegionSelection.SnipAction.Copy, RegionSelection.SelectionMode.RectCorners)
    }

    function search() {
        root.openSelector(
            RegionSelection.SnipAction.Search,
            Config.options.search.imageSearch.useCircleSelection
                ? RegionSelection.SelectionMode.Circle
                : RegionSelection.SelectionMode.RectCorners
        )
    }

    function ocr() {
        root.openSelector(RegionSelection.SnipAction.CharRecognition, RegionSelection.SelectionMode.RectCorners)
    }

    // Record mode is the same surface as a snip, opened with the mode pill
    // already on "Record" (SUPER+S opens it on "Screenshot"; R switches).
    //
    // The old "if already open, close it" here was the only way to STOP a
    // recording: the selector doubled as its own stop button, so pressing
    // record while recording closed the thing that was recording. Stopping
    // now lives in the floating control box that appears once a region is
    // chosen (modules/ii/recording/RecordingPill.qml) -- a surface whose whole
    // job is that recording, visible while it happens.
    function record() {
        root.openSelector(RegionSelection.SnipAction.Record, RegionSelection.SelectionMode.RectCorners)
    }

    function recordWithSound() {
        root.openSelector(RegionSelection.SnipAction.RecordWithSound, RegionSelection.SelectionMode.RectCorners)
    }

    // ── The whole-screen snip (SUPER + P) ─────────────────────────────────────
    //
    // Exactly what SUPER+S does to a dragged region, done to the entire output:
    // grim writes the screen into the temp dir, the same ScreenshotAction crop
    // turns it into a clipboard image, and the temp file is removed on the way
    // out. Nothing is left on disk because `screenSnip.savePath` is empty on
    // this machine -- which is what makes this a TEMPORARY copy: it is the
    // clipboard, and the next copy replaces it.
    //
    // Deliberately NOT a "select the whole screen for me" mode inside
    // RegionSelection. That surface exists to be dragged on: opening it would
    // dim the desktop, take the keyboard and ask for a confirmation click --
    // three interruptions to take a picture that needs no input at all.
    //
    // The two halves are one shell command on purpose. Capturing with one
    // process and cropping with another would leave the temp PNG on disk
    // whenever the second one is interrupted (a reload mid-snip), and the temp
    // dir is a fixed path shared with every other snip.
    // ── The TELL (2026-10-15, reported: "a fullscreen screenshot with zero
    //    feedback") ─────────────────────────────────────────────────────────
    //
    // Everything above is about the PICTURE; this is about the ANSWER. The
    // snip is silent by construction -- it opens no surface, dims nothing,
    // asks for nothing -- so when it works the screen does not change at all
    // and when it fails it looks EXACTLY the same: the key was pressed and
    // nothing whatsoever happened. Both halves of that are the bug.
    //
    // The channel is the one the shell already built for exactly this and
    // never called: `StatusSignal.blink(color, text)`, whose own documentation
    // in BarContent.qml names the screenshot as a caller. It draws the bar's
    // under-island line in the given colour with the sentence beside it, and
    // StatusTell mirrors the same blink into the top-right corner when a
    // fullscreen window owns the screen -- which is precisely where this
    // snip is most likely to be used.
    //
    // The EXIT STATUS is why this is a Process and not the `execDetached` it
    // was: a detached command cannot say whether grim wrote anything, whether
    // magick could read it, or whether wl-copy took the selection, and a
    // silent failure is the half of "no feedback" that actually costs data --
    // the user walks away believing the screenshot is in the clipboard.
    // Failures now blink in the theme's error colour with their own sentence,
    // so both answers are visible and they are told apart by colour.
    readonly property color snipOkColor: "#2BD86B"
    readonly property color snipFailColor: Appearance.colors.colError

    function announceSnip(exitCode) {
        if (exitCode === 0) {
            StatusSignal.blink(root.snipOkColor, Translation.tr("Screenshot copied"))
            return
        }
        console.warn(`[Region Selector] Whole-screen snip: failed with exit code ${exitCode}.`)
        StatusSignal.blink(root.snipFailColor, Translation.tr("Screenshot failed"))
    }

    function screenshotFullScreen() {
        const screen = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name)
            ?? (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
        if (!screen) {
            console.warn("[Region Selector] Whole-screen snip: no screen to capture.")
            StatusSignal.blink(root.snipFailColor, Translation.tr("Screenshot failed"))
            return
        }
        const scale = Hyprland.monitorFor(screen)?.scale ?? 1
        const dir = Directories.screenshotTemp
        const path = `${dir}/image-${screen.name}`
        const saveDir = Config.options.screenSnip.savePath !== ""
            ? Config.options.screenSnip.savePath : ""
        // ScreenshotAction speaks the geometry in PHYSICAL pixels (that is what
        // it crops out of the grim file, and what every other snip multiplies
        // its logical region by -- see RegionSelection.snip).
        const copy = ScreenshotAction.getCommand(
            0, 0, screen.width * scale, screen.height * scale,
            path, ScreenshotAction.Action.Copy, saveDir)
        // Command first, then start: the binding below reads the string, and a
        // press that arrives while the previous snip is still in flight is
        // dropped rather than queued -- two captures of the same instant are
        // one capture too many, and the running one answers for both.
        fullSnip.shellCommand =
            `mkdir -p '${StringUtils.shellSingleQuoteEscape(dir)}'`
            + ` && grim -o '${StringUtils.shellSingleQuoteEscape(screen.name)}' '${StringUtils.shellSingleQuoteEscape(path)}'`
            + ` && ${copy[2]}`
        fullSnip.running = true
    }

    Process {
        id: fullSnip
        property string shellCommand: ""
        command: ["bash", "-c", fullSnip.shellCommand]
        onExited: (exitCode, exitStatus) => root.announceSnip(exitCode)
    }

    IpcHandler {
        target: "region"

        function screenshot() {
            root.screenshot()
        }
        function search() {
            root.search()
        }
        function ocr() {
            root.ocr()
        }
        function record() {
            root.record()
        }
        function recordWithSound() {
            root.recordWithSound()
        }
        // qs -c ii ipc call region screenshotFullScreen
        function screenshotFullScreen() {
            root.screenshotFullScreen()
        }
    }

    GlobalShortcut {
        name: "regionScreenshot"
        description: "Takes a screenshot of the selected region"
        onPressed: root.screenshot()
    }
    GlobalShortcut {
        name: "regionSearch"
        description: "Searches the selected region"
        onPressed: root.search()
    }
    GlobalShortcut {
        name: "regionOcr"
        description: "Recognizes text in the selected region"
        onPressed: root.ocr()
    }
    GlobalShortcut {
        name: "regionRecord"
        description: "Records the selected region"
        onPressed: root.record()
    }
    GlobalShortcut {
        name: "regionRecordWithSound"
        description: "Records the selected region with sound"
        onPressed: root.recordWithSound()
    }
    GlobalShortcut {
        name: "regionScreenshotFull"
        description: "Copies a screenshot of the whole screen to the clipboard"
        onPressed: root.screenshotFullScreen()
    }
}
