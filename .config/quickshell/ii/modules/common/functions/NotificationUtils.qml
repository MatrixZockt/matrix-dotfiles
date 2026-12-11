pragma Singleton
import Quickshell

Singleton {
    id: root
    /**
     * @param { string } summary 
     * @returns { string }
     */
    function findSuitableMaterialSymbol(summary = "") {
        const defaultType = 'chat';
        if (summary.length === 0) return defaultType;

        const keywordsToTypes = {
            // A clip, drawn as the camera that made it. Before this, the shell's
            // own recording notices ("Video copied · 0:12", services/
            // QuickRecord.qml) wore the default speech bubble and read as a
            // message someone had sent.
            'video': 'videocam',
            'reboot': 'restart_alt',
            'record': 'screen_record',
            'battery': 'power',
            'power': 'power',
            'screenshot': 'desktop_windows',
            'welcome': 'waving_hand',
            'time': 'scheduleb',
            'installed': 'download',
            'configuration reloaded': 'reset_wrench',
            'unable': 'question_mark',
            "couldn't": 'question_mark',
            'config': 'reset_wrench',
            'update': 'update',
            'ai response': 'neurology',
            'control': 'settings',
            'upsca': 'compare',
            'music': 'queue_music',
            'install': 'deployed_code',
            'input': 'keyboard_alt',
            'preedit': 'keyboard_alt',
            'startswith:file': 'folder_copy', // Declarative startsWith check
            // Media notices (services/Volumes.qml) say what was plugged in, so
            // the notice wears the same drawing the drive has in the file
            // manager rather than the generic speech bubble.
            'sd card': 'sd_card',
            'usb stick': 'usb',
            'solid-state': 'hard_drive',
            'hard disk': 'hard_drive_2',
            // A device that could not be told apart still gets a drive, not a
            // speech bubble. Last, so the four above win when they match.
            'drive': 'hard_drive',
        };

        const lowerSummary = summary.toLowerCase();

        for (const [keyword, type] of Object.entries(keywordsToTypes)) {
            if (keyword.startsWith('startswith:')) {
                const startsWithKeyword = keyword.replace('startswith:', '');
                if (lowerSummary.startsWith(startsWithKeyword)) {
                    return type;
                }
            } else if (lowerSummary.includes(keyword)) {
                return type;
            }
        }

        return defaultType;
    }

    /**
     * @param { number | string | Date } timestamp 
     * @returns { string }
     */
    function getFriendlyNotifTimeString(timestamp) {
        if (!timestamp) return '';
        const messageTime = new Date(timestamp);
        const now = new Date();
        const diffMs = now.getTime() - messageTime.getTime();

        // Less than 1 minute
        if (diffMs < 60000)
            return 'Now';

        // Same day - show relative time
        if (messageTime.toDateString() === now.toDateString()) {
            const diffMinutes = Math.floor(diffMs / 60000);
            const diffHours = Math.floor(diffMs / 3600000);

            if (diffHours > 0) {
                return `${diffHours}h`;
            } else {
                return `${diffMinutes}m`;
            }
        }

        // Yesterday
        if (messageTime.toDateString() === new Date(now.getTime() - 86400000).toDateString())
            return 'Yesterday';

        // Older dates
        return Qt.formatDateTime(messageTime, "MMMM dd");
    }

    /**
     * One comparable spelling of an app, for matching a notification's sender
     * against the mute list.
     *
     * The same app arrives in three spellings -- `appName` ("WhatsApp
     * Desktop"), `desktopEntry` ("whatsapp-linux-desktop.desktop") and
     * `appIcon` (a full path into the icon theme) -- and no two of them are
     * equal. Reducing each to words: basename (identities arrive as paths), no
     * file extension, lowercase, every run of punctuation or space collapsed to
     * a single space.
     *
     * Shared by the daemon (services/Notifications.qml), which decides whether
     * to stay silent, and the Settings page, which draws the switch: if the two
     * disagreed about what "the same app" means, the row would say Muted while
     * the card kept arriving.
     *
     * @param { string } value
     * @returns { string }
     */
    function normalizeAppIdentity(value) {
        if (typeof value !== "string" || value.length === 0)
            return "";
        return value.split("/").pop()
            .replace(/\.desktop$/i, "")
            .replace(/\.(png|svg|xpm|ico|jpe?g|gif)$/i, "")
            .toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
    }

    /**
     * Is any spelling of this sender on the mute list?
     *
     * Whole-identity equality, not substring: muting "discord" must not mute
     * an unrelated app whose name merely contains the word, and muting
     * "Discord Canary" must not mute "Discord".
     *
     * @param { string[] } identities
     * @param { string[] } mutedApps
     * @returns { boolean }
     */
    function isIdentityMuted(identities, mutedApps) {
        return root.containsIdentity(identities, mutedApps);
    }

    /**
     * Is any spelling of this sender on the given list?
     *
     * The same whole-identity comparison `isIdentityMuted` documents, without
     * the mute semantics: "Do not disturb, except these apps" needs exactly
     * this question asked of a different list, and answering it with a
     * function named "muted" would invite the two being wired together by
     * accident.
     *
     * @param { string[] } identities
     * @param { string[] } list
     * @returns { boolean }
     */
    function containsIdentity(identities, list) {
        const wanted = (list ?? [])
            .map((a) => root.normalizeAppIdentity(a))
            .filter((t) => t.length > 0);
        if (wanted.length === 0)
            return false;
        for (const raw of (identities ?? [])) {
            const token = root.normalizeAppIdentity(raw);
            if (token.length > 0 && wanted.indexOf(token) >= 0)
                return true;
        }
        return false;
    }

    /**
     * The mute list with one app's state changed. Copy-on-write: the config
     * adapter only sees a new array, and the identity that was already on the
     * list is replaced rather than duplicated.
     *
     * @param { string[] } mutedApps
     * @param { string } appName
     * @param { boolean } muted
     * @returns { string[] }
     */
    /**
     * The epoch-ms moment a DND window ends, or 0 for "no timer".
     *
     * Shared by the shell (which enforces the deadline) and Settings (which
     * sets it), so the two cannot disagree about what "30 minutes" means.
     *
     * @param { number } durationMin
     * @param { number } nowMs
     * @returns { number }
     */
    function dndDeadline(durationMin, nowMs) {
        const minutes = Number(durationMin) || 0;
        if (!(minutes > 0))
            return 0;
        return Number(nowMs) + minutes * 60000;
    }

    /**
     * Is Do not disturb in force? A deadline in the past means it ended on its
     * own, which is the whole point of it having one.
     *
     * @param { boolean } enabled
     * @param { number } dndUntil
     * @param { number } nowMs
     * @returns { boolean }
     */
    function dndActive(enabled, dndUntil, nowMs) {
        if (enabled !== true)
            return false;
        const until = Number(dndUntil) || 0;
        return until <= 0 || Number(nowMs) < until;
    }

    function withAppMuted(mutedApps, appName, muted) {
        const key = root.normalizeAppIdentity(appName);
        const list = (mutedApps ?? []).filter((a) => root.normalizeAppIdentity(a) !== key);
        if (muted && key.length > 0)
            list.push(appName);
        return list;
    }

    function processNotificationBody(body, appName) {
        let processedBody = String(body ?? "")

        // Clean Chromium-based browsers notifications - remove first line
        if (appName) {
            const lowerApp = appName.toLowerCase()
            const chromiumBrowsers = [
                "brave", "chrome", "chromium", "vivaldi", "opera", "microsoft edge"
            ]

            if (chromiumBrowsers.some(name => lowerApp.includes(name))) {
                const lines = body.split('\n\n')

                if (lines.length > 1 && lines[0].startsWith('<a')) {
                    processedBody = lines.slice(1).join('\n\n')
                }
            }
        }

        // ── Keep the body inside the card ────────────────────────────────────
        //
        // A notification body is arbitrary HTML from whatever sent it -- and a
        // browser's is a fragment of a real document. Qt lays rich text out at
        // the widest intrinsic thing it can find, and a single fixed width in
        // that fragment (an `<img width="1200">`, a `style="width:900px"` on a
        // marketing email's wrapper div, a `white-space: pre` line) makes the
        // whole text document that wide. The visible result is text that wraps
        // at 1200px inside a 420px card: lines run off the panel and are cut by
        // its edge, and the row's measured height is a fraction of what it
        // draws, so the card overlaps the one below it.
        //
        // So the fragment is reduced to something a card can hold: no document
        // machinery, no fixed widths or heights, no whitespace rules that
        // suppress wrapping, and no `<pre>` (which keeps its own line lengths).
        // Images are then sized by the `<style>` the call sites prepend.
        processedBody = processedBody
            .replace(/<(style|script|head|template)[\s\S]*?<\/\1>/gi, "")
            .replace(/<(link|meta)[^>]*>/gi, "")
            .replace(/\s(?:width|height)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, "")
            .replace(/white-space\s*:\s*[^;"']+;?/gi, "")
            .replace(/<pre\b[^>]*>/gi, "<div>")
            .replace(/<\/pre>/gi, "</div>")
            // ── Type size is the card's, never the sender's (2026-12-06) ─────
            //
            // The width pass above stops a fragment from being 1200px wide;
            // this stops it from being 40px TALL per line, which is the other
            // half of the same failure and the one that was actually on
            // screen: a browser notification carrying `<h2>`/`font-size`
            // markup drew its body at two or three times the row's font, so
            // each line was taller than the line box it was given. The result
            // read as lines drawn on top of each other -- ascenders from the
            // next line in the previous line's descenders -- and a thumbnail
            // notification showed it worst.
            //
            // A notification body is a PREVIEW. It is read in a 420px card, in
            // the same type as the row around it; the document itself is one
            // click away, at full size, with its headings intact. So headings
            // become plain blocks, `<big>`/`<small>`/`<font>` lose their
            // meaning, and any inline `font-size`/`font` declaration is
            // dropped. Colors and emphasis (b/i/a) are kept -- they carry
            // meaning without changing the geometry of the row.
            // A heading's LINE BREAK is kept (it is structure, not type size):
            // mapped to a `<br/>` rather than to `</div>`, because Qt's rich
            // text engine ran the block after a div straight on to the end of
            // it -- "It's called Blender OS.It gives your ..." -- while a br
            // is exactly "the line ends here" in every engine.
            .replace(/<h[1-6]\b[^>]*>/gi, "")
            .replace(/<\/h[1-6]>/gi, "<br/>")
            .replace(/<\/?(?:big|small)\b[^>]*>/gi, "")
            .replace(/<\/?font\b[^>]*>/gi, "")
            .replace(/font-size\s*:\s*[^;"']+;?/gi, "")
            .replace(/font\s*:\s*[^;"']+;?/gi, "")

        processedBody = processedBody.replace(/<img/gi, '\n\n<img');
        
        return processedBody
    }
}
