/*
 * x11-clip-bridge: copy text from the X11 CLIPBOARD to the Wayland clipboard.
 *
 * Why this exists
 * ---------------
 * Hyprland 0.57.2 advertises an X11 selection to Wayland clients, but the
 * data transfer through its XWayland clipboard code hangs or returns empty
 * on this machine (wl-paste --list-types shows the types, reading them times
 * out). That breaks copy buttons in XWayland apps such as Claude Desktop:
 * the copy lands in the X11 clipboard, but Wayland apps and the clipboard
 * watchers never get the bytes.
 *
 * This daemon watches CLIPBOARD ownership with XFixes. When an X11 client
 * takes the clipboard, it reads the text directly over X11 (UTF8_STRING with
 * INCR support) and hands it to wl-copy as text/plain. Wayland apps and the
 * existing watchers then see an ordinary Wayland selection they can read.
 *
 * It only handles text. A selection that offers an image or a file list is
 * left alone, even when it also advertises a text target: Chromium/Electron
 * copy-image selections often include text/html or text/plain, and turning
 * those into a text/plain Wayland selection replaced the picture with a huge
 * text/binary stream on Ctrl+V. TARGETS is checked before reading text.
 */
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/extensions/Xfixes.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t g_run = 1;
static void on_signal(int sig) { (void)sig; g_run = 0; }

struct buf {
    char *data;
    size_t len;
    size_t cap;
};

static int buf_append(struct buf *b, const char *p, size_t n) {
    if (n == 0) return 1;
    if (b->len + n + 1 > b->cap) {
        size_t cap = b->cap ? b->cap * 2 : 4096;
        while (cap < b->len + n + 1) cap *= 2;
        char *d = realloc(b->data, cap);
        if (!d) return 0;
        b->data = d;
        b->cap = cap;
    }
    memcpy(b->data + b->len, p, n);
    b->len += n;
    b->data[b->len] = '\0';
    return 1;
}

static int wait_event(Display *d, int timeout_ms, XEvent *out) {
    for (;;) {
        if (XPending(d)) {
            XNextEvent(d, out);
            return 1;
        }
        if (timeout_ms <= 0) return 0;
        struct pollfd pfd = { .fd = ConnectionNumber(d), .events = POLLIN };
        int r = poll(&pfd, 1, timeout_ms);
        if (r <= 0) return 0;
    }
}

static int read_property_all(Display *d, Window w, Atom prop, struct buf *out,
                             Atom *type_out) {
    unsigned char *data = NULL;
    Atom type = None;
    int fmt = 0;
    unsigned long n = 0, after = 0;
    if (XGetWindowProperty(d, w, prop, 0, 0x1fffffffL, True, AnyPropertyType,
                           &type, &fmt, &n, &after, &data) != Success)
        return 0;
    if (type_out) *type_out = type;
    if (data && n > 0 && fmt == 8) {
        int ok = buf_append(out, (char *)data, (size_t)n);
        if (data) XFree(data);
        return ok && type != None;
    }
    if (data) XFree(data);
    return type != None;
}

static char *read_selection(Display *d, Window win, Atom clip, Atom target,
                            Atom prop, Atom incr, size_t *len_out) {
    XDeleteProperty(d, win, prop);
    XConvertSelection(d, clip, target, prop, win, CurrentTime);
    XFlush(d);

    int got = 0;
    int waited = 0;
    while (waited < 3000) {
        XEvent e;
        if (!wait_event(d, 100, &e)) {
            waited += 100;
            continue;
        }
        if (e.type == SelectionNotify && e.xselection.selection == clip &&
            e.xselection.target == target) {
            if (e.xselection.property == None) return NULL;
            got = 1;
            break;
        }
    }
    if (!got) return NULL;

    struct buf b = {0};
    Atom type = None;
    if (!read_property_all(d, win, prop, &b, &type)) {
        free(b.data);
        return NULL;
    }

    if (type == incr) {
        /* Chunks arrive as PropertyNotify NEW_VALUE on our window. */
        int chunks = 0;
        int idle = 0;
        while (idle < 3000 && chunks < 4096) {
            XEvent e;
            if (!wait_event(d, 100, &e)) {
                idle += 100;
                continue;
            }
            if (e.type != PropertyNotify || e.xproperty.window != win ||
                e.xproperty.atom != prop)
                continue;
            if (e.xproperty.state != PropertyNewValue) continue;
            idle = 0;
            chunks++;
            struct buf chunk = {0};
            Atom ct = None;
            if (!read_property_all(d, win, prop, &chunk, &ct)) {
                free(chunk.data);
                break;
            }
            if (chunk.len == 0) {
                free(chunk.data);
                break;
            }
            if (!buf_append(&b, chunk.data, chunk.len)) {
                free(chunk.data);
                free(b.data);
                return NULL;
            }
            free(chunk.data);
        }
    }

    if (!b.data || b.len == 0) {
        free(b.data);
        return NULL;
    }
    if (len_out) *len_out = b.len;
    return b.data;
}

/* Does this X11 selection offer an image or file target? Those selections
 * must stay on the X11 side untouched: re-owning them as text/plain drops the
 * image and makes Ctrl+V paste the text fallback instead of the picture. */
static int selection_has_media(Display *d, Window win, Atom clip, Atom prop) {
    Atom targets = XInternAtom(d, "TARGETS", False);
    XDeleteProperty(d, win, prop);
    XConvertSelection(d, clip, targets, prop, win, CurrentTime);
    XFlush(d);

    int got = 0;
    int waited = 0;
    while (waited < 1500) {
        XEvent e;
        if (!wait_event(d, 100, &e)) {
            waited += 100;
            continue;
        }
        if (e.type == SelectionNotify && e.xselection.selection == clip &&
            e.xselection.target == targets) {
            if (e.xselection.property == None) return 0;
            got = 1;
            break;
        }
    }
    if (!got) return 0;

    unsigned char *data = NULL;
    Atom type = None;
    int fmt = 0;
    unsigned long n = 0, after = 0;
    if (XGetWindowProperty(d, win, prop, 0, 0x1fffffffL, True, XA_ATOM,
                           &type, &fmt, &n, &after, &data) != Success)
        return 0;

    int media = 0;
    if (data && fmt == 32 && type == XA_ATOM) {
        Atom *atoms = (Atom *)data;
        for (unsigned long i = 0; i < n; i++) {
            char *name = XGetAtomName(d, atoms[i]);
            if (!name) continue;
            if (strncmp(name, "image/", 6) == 0 ||
                strcmp(name, "text/uri-list") == 0 ||
                strcmp(name, "x-special/gnome-copied-files") == 0 ||
                strcmp(name, "application/x-kde-cutselection") == 0)
                media = 1;
            XFree(name);
            if (media) break;
        }
    }
    if (data) XFree(data);
    return media;
}

static int wl_copy_text(const char *text, size_t len) {
    int p[2];
    if (pipe(p) != 0) return 0;
    pid_t pid = fork();
    if (pid < 0) {
        close(p[0]);
        close(p[1]);
        return 0;
    }
    if (pid == 0) {
        dup2(p[0], STDIN_FILENO);
        close(p[0]);
        close(p[1]);
        execlp("wl-copy", "wl-copy", "--type", "text/plain", (char *)NULL);
        _exit(127);
    }
    close(p[0]);
    size_t off = 0;
    int ok = 1;
    while (off < len) {
        ssize_t w = write(p[1], text + off, len - off);
        if (w < 0) {
            if (errno == EINTR) continue;
            ok = 0;
            break;
        }
        off += (size_t)w;
    }
    close(p[1]);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    return ok && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

int main(void) {
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGPIPE, SIG_IGN);

    Display *d = XOpenDisplay(NULL);
    if (!d) {
        fprintf(stderr, "x11-clip-bridge: cannot open display\n");
        return 1;
    }

    int event_base = 0, error_base = 0;
    if (!XFixesQueryExtension(d, &event_base, &error_base)) {
        fprintf(stderr, "x11-clip-bridge: XFixes not available\n");
        XCloseDisplay(d);
        return 1;
    }
    {
        int major = 0, minor = 0;
        XFixesQueryVersion(d, &major, &minor);
    }

    Window root = DefaultRootWindow(d);
    Window win = XCreateSimpleWindow(d, root, 0, 0, 1, 1, 0, 0, 0);
    Atom clip = XInternAtom(d, "CLIPBOARD", False);
    Atom utf8 = XInternAtom(d, "UTF8_STRING", False);
    Atom prop = XInternAtom(d, "X11_CLIP_BRIDGE_DATA", False);
    Atom incr = XInternAtom(d, "INCR", False);

    XSelectInput(d, win, PropertyChangeMask);
    XFixesSelectSelectionInput(d, root, clip,
        XFixesSetSelectionOwnerNotifyMask |
        XFixesSelectionWindowDestroyNotifyMask |
        XFixesSelectionClientCloseNotifyMask);

    char *last = NULL;
    size_t last_len = 0;

    while (g_run) {
        XEvent e;
        if (!wait_event(d, 500, &e)) continue;
        if (e.type != event_base + XFixesSelectionNotify) continue;
        XFixesSelectionNotifyEvent *se = (XFixesSelectionNotifyEvent *)&e;
        if (se->selection != clip || se->owner == None) continue;

        if (selection_has_media(d, win, clip, prop)) {
            /* Reset the dedupe cache: if the same text is copied again after
             * an image, it must still be bridged to Wayland. */
            free(last);
            last = NULL;
            last_len = 0;
            continue;
        }

        size_t got_len = 0;
        char *text = read_selection(d, win, clip, utf8, prop, incr, &got_len);
        if (!text) {
            /* Some older toolkits only speak STRING. */
            text = read_selection(d, win, clip, XA_STRING, prop, incr, &got_len);
        }
        if (!text) continue;

        if (last && last_len == (size_t)got_len && memcmp(last, text, (size_t)got_len) == 0) {
            free(text);
            continue;
        }
        if (wl_copy_text(text, (size_t)got_len)) {
            free(last);
            last = text;
            last_len = (size_t)got_len;
        } else {
            free(text);
        }
    }

    free(last);
    XDestroyWindow(d, win);
    XCloseDisplay(d);
    return 0;
}
