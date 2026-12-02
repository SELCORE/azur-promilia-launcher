"""Small, targeted patches applied to the CrossOver Wine source before building.

usage: python3 -I runtime/patches/apply.py <wine source dir>

Running it again on an already patched tree is fine: patches that are already in place are skipped.

1. ascii-keymap (dlls/winemac.drv/cocoa_app.m)
   Wine builds its key map (key names, characters for games that read raw keys) from the current
   Mac keyboard layout. With the Korean input method that layout is "2-Set Hangul", so games show
   ㅓ/ㅣ instead of J/L for their shortcuts and raw typing produces loose jamo. When the current
   layout is not ASCII-capable (or is a Hangul layout), use the user's ASCII-capable layout (ABC/US)
   for the key map instead. Text typed through the Mac input method (marked text, Nexon Plug, games
   that enable IME) is not affected. Set WINE_MAC_NATIVE_KEYMAP=1 to get the old behaviour.

2. no-layout-switch (dlls/winemac.drv/keyboard.c)
   When a Windows program calls ActivateKeyboardLayout (Unity games do it whenever they get
   focus), Wine switched the Mac's input source to match, so choosing ABC on the Mac got undone.
   Keep the Mac's input source as the user set it. Set WINE_MAC_ALLOW_LAYOUT_SWITCH=1 to restore.

3. ime-fallback (winemac.drv keyboard.c, cocoa_window.m, event.c, macdrv_main.c; win32u message.c)
   Some games turn the Windows IME off for their window (no input context), so the Mac input
   method never sees their keys and Korean comes out as loose jamo. For programs that opt in
   with the Mac Driver option "ImeFallback" (the launcher sets it for AzurPromilia.exe under
   HKCU\\Software\\Wine\\AppDefaults\\AzurPromilia.exe\\Mac Driver), a key pressed while a Mac
   input method is active and the focused window has no input context goes to the input method
   first. Text it commits is sent as Unicode input (VK_PACKET -> WM_CHAR) before the key itself,
   so it arrives before Enter. Letter keys the input method used are still sent (games use them
   as controls) but marked so TranslateMessage makes no character for them; editing keys it used
   (Backspace inside a syllable and so on) are not sent. The syllable being composed is not shown
   until it is committed, because the game has no way to display it. Windows that have an input
   context (Nexon Plug, password fields that turn the IME off on purpose in other programs) are
   unchanged. WINE_MAC_IME_FALLBACK=0/1 overrides the option.
   Auto-repeats of letters the input method used (holding a movement key) skip the input
   method, and whether an input method is active is remembered until the input source
   changes, so held keys cost no round trips to the Cocoa main thread (p3).
   Escape never goes through the input method: it is sent to the game as is, and any syllable
   left in the input method (moving with WASD in Korean mode leaves one) is discarded (p5).

4. game-mode (loader/wine_info.plist.in)
   Wine's loader embeds an Info.plist in its binary, and macOS takes the app category from it.
   Add LSApplicationCategoryType = public.app-category.games and LSSupportsGameMode so macOS can
   turn Game Mode on (CPU/GPU priority for the game, less background work) in full screen (p4).
   macOS ignores this embedded plist when registering the process, so see 5 as well.

5. app-bundle (dlls/ntdll/unix/loader.c)
   Start every Windows program from <TMPDIR>/winetemp-.../<name>.exe.app/Contents/MacOS/<name>.exe,
   a hard link to the loader inside a small app bundle with an Info.plist (game category,
   LSSupportsGameMode) and an ntdll.so link. macOS then registers it as an app named after the
   .exe and marked as a game. Set AZUR_NO_APP_BUNDLE=1 to start programs the old way (p4).

6. fd-poll-guard (server/fd.c)
   Objects without a Unix fd (device files, pipes, sockets that are not set up yet) get a pseudo fd
   that is not in wineserver's poll array (poll_index -1). Some paths still call set_fd_events() on
   them (an async on the read/write queue being reselected, POLLERR handling), and upstream then
   fails assert(poll_users[user] == fd) and wineserver aborts. Every Windows program is left
   waiting on a server that is gone: the game and Nexon Plug freeze with two threads spinning.
   It shows up a minute or so into Azur Promilia (after the anti-cheat's device probes). There is
   nothing to poll for such an fd, so ignore the call and say so once on stderr (p7).

7. (removed) ds-vivid-lightbar: tried and rolled back, not part of the runtime.

8. audio-follow-default (dlls/winecoreaudio.drv/coreaudio.c)
   Wine plays each stream through a HAL output unit pinned to the Mac device that was the default
   when the game opened it. Switching the Mac's output (AirPods, external speakers, a monitor)
   leaves the game on the old device, and when that device goes away the game goes silent: Wine
   never tells Windows programs that the default device changed, so they don't reopen. A playback
   stream opened on the device that is the Mac's default output now uses Apple's DefaultOutput unit
   instead, which follows the system default by itself (it also converts to the new device's
   sample rate and channels). Streams on a device the program picked by name stay pinned, and
   capture is unchanged. WINE_COREAUDIO_FOLLOW_DEFAULT=0 restores the old behaviour (p8).

9. semaphore-reuse (dlls/ntdll/unix/sync.c, server.c, file.c, unix_private.h)
   Azur Promilia's main thread creates an unnamed semaphore and closes it again right away, about
   10,000 times a second (166 times a frame), never waiting on it in between. Each create and each
   close is a round trip to wineserver: 20 us a pair under Rosetta, 3+ ms of every frame on the
   thread that limits the frame rate. A semaphore that was closed without ever being released,
   waited on, queried or duplicated is exactly what a new one would be, so NtClose parks it (the
   server keeps the handle) and the next NtCreateSemaphore with the same access and maximum gets it
   back without asking the server. Only unnamed, non-inheritable semaphores created with count 0 take
   part, at most 16 are parked, and a parked handle behaves as closed: every entry point that could
   use it (release, query, the waits, duplicate, object info, close) rejects it.
   WINE_AZUR_SEMAPHORE_REUSE=0 turns it off.

10. virtual-lock-bounce (dlls/ntdll/unix/virtual.c)
   Reads and ioctls on devices (every HID report from a controller, twice: the read and its
   completion) go to wineserver through virtual_locked_server_call, which holds the process-wide
   virtual memory mutex for the whole round trip so the reply can be read straight into the caller's
   buffer. Azur Promilia has three threads reading the controller that way, and meanwhile its main
   thread waits on that mutex in NtAllocateVirtualMemory/NtFreeVirtualMemory (up to 4% of its
   samples). Replies of up to 4096 bytes now go to a buffer on the stack first: the mutex is taken
   only to check the caller's buffer before the call and to copy into it afterwards (with the same
   write watch handling as before). Larger replies are unchanged. Off unless
   WINE_AZUR_VIRTUAL_BOUNCE=1 (p10; opt-in since p11, because the one in-game comparison showed
   no gain: the low-spec engine turns it on, see 12).

11. hid-rate-limit (dlls/winebus.sys/bus_iohid.c)
   A controller that reports all the time (a DualSense sends 250 reports a second even when
   nobody touches it) costs a round trip through winedevice, wineserver and the game for every
   report and every reader in the game: 13% + 10% of an M5 Pro core in wineserver and winedevice
   with four readers, before the game's own reader threads. WINE_AZUR_HID_MAX_HZ=N (10-1000) passes
   on at most N input reports a second per device. A report that comes too soon waits, and the
   newest waiting report is sent when its turn comes (from the IOHID wait loop, so the last state
   of a controller that goes quiet still arrives, at most 1/N s late); a report with another
   report ID sends the waiting one first, so nothing gets out of order. Unset or 0: every report
   is passed on as before (p11).

12. engine-defaults (dlls/ntdll/unix/loader.c)
   One build, several engines: if <prefix>/share/wine/azur-engine.env exists, every Wine process
   reads it at startup and sets each NAME=value line as an environment variable unless that
   variable is already set (so the launcher and the user still win). Lines starting with # are
   ignored. The standard engine ships without the file; the low-spec engine ships one that turns
   on the switches meant for Macs with few fast cores (build-runtime.sh, VARIANT=lite).
   AZUR_NO_ENGINE_DEFAULTS=1 skips the file (p11).
"""
import os
import sys

src = sys.argv[1]


def patch(rel, name, old, new, count=1):
    """Replace old with new in src/rel; skip if new is already there."""
    path = os.path.join(src, rel)
    text = open(path, encoding="utf-8").read()
    if new in text:
        print(f"{rel}: {name} already applied")
        return
    n = text.count(old)
    if n == 0 or (count and n != count):
        raise SystemExit(f"{rel}: patch '{name}' expected {count or 'some'} match(es), found {n}")
    open(path, "w", encoding="utf-8").write(text.replace(old, new))
    print(f"{rel}: applied {name} ({n}x)")


def insert_before(rel, name, anchor, block, marker):
    """Insert block before the first anchor in src/rel unless marker is already present."""
    path = os.path.join(src, rel)
    text = open(path, encoding="utf-8").read()
    if marker in text:
        print(f"{rel}: {name} already applied")
        return
    idx = text.find(anchor)
    if idx < 0:
        raise SystemExit(f"{rel}: patch '{name}': anchor not found: {anchor[:60]!r}")
    open(path, "w", encoding="utf-8").write(text[:idx] + block + text[idx:])
    print(f"{rel}: applied {name}")


# ---------------------------------------------------------------- 1. ascii-keymap
insert_before("dlls/winemac.drv/cocoa_app.m", "ascii-keymap helper", "@implementation", r'''
/* azur-promilia-launcher: use an ASCII-capable layout for the key map when the current
 * Mac layout can't type ASCII (e.g. 2-Set Hangul). See runtime/patches/apply.py. */
static TISInputSourceRef azur_copy_keymap_layout(void)
{
    TISInputSourceRef layout = TISCopyCurrentKeyboardLayoutInputSource();
    if (layout && !getenv("WINE_MAC_NATIVE_KEYMAP"))
    {
        CFBooleanRef ascii = TISGetInputSourceProperty(layout, kTISPropertyInputSourceIsASCIICapable);
        CFStringRef sid = TISGetInputSourceProperty(layout, kTISPropertyInputSourceID);
        BOOL hangul = sid && (CFStringFind(sid, CFSTR("Hangul"), kCFCompareCaseInsensitive).location != kCFNotFound ||
                              CFStringFind(sid, CFSTR("Korean"), kCFCompareCaseInsensitive).location != kCFNotFound);
        if (!ascii || !CFBooleanGetValue(ascii) || hangul)
        {
            TISInputSourceRef fallback = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
            if (fallback)
            {
                CFRelease(layout);
                layout = fallback;
            }
        }
    }
    return layout;
}

''', "azur_copy_keymap_layout(void)")

patch("dlls/winemac.drv/cocoa_app.m", "ascii-keymap",
      "inputSourceLayout = TISCopyCurrentKeyboardLayoutInputSource();",
      "inputSourceLayout = azur_copy_keymap_layout();", 0)

# ---------------------------------------------------------------- 2. no-layout-switch
patch("dlls/winemac.drv/keyboard.c", "no-layout-switch",
      "if (macdrv_select_input_source(layout->input_source))",
      "if (getenv(\"WINE_MAC_ALLOW_LAYOUT_SWITCH\") ? macdrv_select_input_source(layout->input_source) : TRUE)")

patch("dlls/winemac.drv/keyboard.c", "stdlib.h",
      '#include "config.h"\n\n', '#include "config.h"\n#include <stdlib.h>\n\n')

# ---------------------------------------------------------------- 3. ime-fallback
# Shared declarations
patch("dlls/winemac.drv/macdrv_cocoa.h", "ime-fallback decl",
      "extern bool macdrv_ime_process_key(int keyc, unsigned int flags, int repeat, void *data);\n",
      "extern bool macdrv_ime_process_key(int keyc, unsigned int flags, int repeat, void *data);\n"
      "/* azur-promilia-launcher ime-fallback, see runtime/patches/apply.py */\n"
      "#define MACDRV_AZUR_FALLBACK_HIMC ((void *)(unsigned long)0x415a5552)\n"
      "extern int macdrv_azur_ime_compose_key(int keyc, unsigned int flags, unsigned short *buf, int buflen,\n"
      "                                       bool *consumed);\n")

patch("dlls/winemac.drv/macdrv.h", "ime-fallback decl",
      "extern void macdrv_key_event(HWND hwnd, const macdrv_event *event);\n",
      "extern void macdrv_key_event(HWND hwnd, const macdrv_event *event);\n"
      "extern bool azur_ime_fallback;  /* azur-promilia-launcher ime-fallback */\n"
      "extern void macdrv_azur_send_text(HWND hwnd, const WCHAR *text, int len, unsigned int time);\n")

# Option: Mac Driver "ImeFallback" (per app through AppDefaults), env WINE_MAC_IME_FALLBACK overrides
patch("dlls/winemac.drv/macdrv_main.c", "ime-fallback option var",
      "bool use_precise_scrolling = true;\n",
      "bool use_precise_scrolling = true;\n"
      "bool azur_ime_fallback = false;  /* azur-promilia-launcher ime-fallback */\n")

patch("dlls/winemac.drv/macdrv_main.c", "ime-fallback option read",
      '    if (!get_config_key(hkey, appkey, "UsePreciseScrolling", buffer, sizeof(buffer)))\n',
      '    /* azur-promilia-launcher ime-fallback, see runtime/patches/apply.py */\n'
      '    if (!get_config_key(hkey, appkey, "ImeFallback", buffer, sizeof(buffer)))\n'
      '        azur_ime_fallback = IS_OPTION_TRUE(buffer[0]);\n'
      '    {\n'
      '        const char *env = getenv("WINE_MAC_IME_FALLBACK");\n'
      '        if (env && *env) azur_ime_fallback = IS_OPTION_TRUE(env[0]);\n'
      '    }\n\n'
      '    if (!get_config_key(hkey, appkey, "UsePreciseScrolling", buffer, sizeof(buffer)))\n')

# Cocoa side: capture committed text while our key is being handled
insert_before("dlls/winemac.drv/cocoa_window.m", "ime-fallback capture var", "@implementation", r'''
/* azur-promilia-launcher ime-fallback: text the input method commits while
 * macdrv_azur_ime_compose_key runs (main thread only). */
static NSMutableString* azur_capture_text;

''', "static NSMutableString* azur_capture_text;")

patch("dlls/winemac.drv/cocoa_window.m", "ime-fallback completeText",
      "    - (void) completeText:(NSString*)text\n"
      "    {\n"
      "        macdrv_event* event;\n"
      "        WineWindow* window = (WineWindow*)[self window];\n\n",
      "    - (void) completeText:(NSString*)text\n"
      "    {\n"
      "        macdrv_event* event;\n"
      "        WineWindow* window = (WineWindow*)[self window];\n\n"
      "        if (azur_capture_text && [window himc] == MACDRV_AZUR_FALLBACK_HIMC)\n"
      "        {\n"
      "            if (text) [azur_capture_text appendString:text];\n"
      "            [self clearMarkedText];\n"
      "            return;\n"
      "        }\n\n")

insert_before("dlls/winemac.drv/cocoa_window.m", "ime-fallback compose function",
              "void macdrv_clear_ime_text(void)\n", r'''/***********************************************************************
 *              macdrv_azur_ime_compose_key
 *
 * azur-promilia-launcher ime-fallback: like macdrv_ime_process_key, for windows without a
 * Windows input context. Text the input method commits during the call is returned in buf
 * instead of being posted as IM_SET_TEXT. Returns its length; *consumed tells whether the
 * input method used the key.
 */
int macdrv_azur_ime_compose_key(int keyc, unsigned int flags, unsigned short *buf, int buflen, bool *consumed)
{
    __block int len = 0;
    __block bool ret = false;

    OnMainThread(^{
        WineWindow* window = (WineWindow*)[NSApp keyWindow];
        if (![window isKindOfClass:[WineWindow class]])
        {
            window = (WineWindow*)[NSApp mainWindow];
            if (![window isKindOfClass:[WineWindow class]])
                window = [[WineApplicationController sharedController] frontWineWindow];
        }

        if (window)
        {
            NSUInteger localFlags = flags;
            CGEventRef c;
            NSEvent* event;

            fix_device_modifiers_by_generic(&localFlags);
            c = CGEventCreateKeyboardEvent(NULL, keyc, true);
            CGEventSetFlags(c, localFlags);
            event = [NSEvent eventWithCGEvent:c];
            CFRelease(c);

            window.himc = MACDRV_AZUR_FALLBACK_HIMC;
            window.commandDone = FALSE;
            azur_capture_text = [[NSMutableString alloc] init];
            ret = [[[window contentView] inputContext] handleEvent:event] && !window.commandDone;
            len = MIN((int)[azur_capture_text length], buflen);
            if (len > 0) [azur_capture_text getCharacters:buf range:NSMakeRange(0, len)];
            [azur_capture_text release];
            azur_capture_text = nil;
        }
    });

    *consumed = ret;
    return len;
}

''', "int macdrv_azur_ime_compose_key(")

# Commits that happen outside a key press (focus change, input source switch) arrive as
# IM_SET_TEXT with our marker; send them as Unicode input too.
patch("dlls/winemac.drv/event.c", "ime-fallback async commit",
      "    if (event->im_set_text.complete) post_ime_update(hwnd, -1, NULL, text);\n",
      "    if (event->im_set_text.himc == MACDRV_AZUR_FALLBACK_HIMC)\n"
      "    {\n"
      "        /* azur-promilia-launcher ime-fallback: no IME context, send committed text as input */\n"
      "        if (event->im_set_text.complete && text && text[0])\n"
      "            macdrv_azur_send_text(hwnd, text, lstrlenW(text), 0);\n"
      "        free(text);\n"
      "        return;\n"
      "    }\n\n"
      "    if (event->im_set_text.complete) post_ime_update(hwnd, -1, NULL, text);\n")

# Key path
insert_before("dlls/winemac.drv/keyboard.c", "ime-fallback key handler",
              "/***********************************************************************\n"
              " *              macdrv_key_event\n", r'''/***********************************************************************
 *              azur-promilia-launcher ime-fallback (see runtime/patches/apply.py)
 */
#define AZUR_IME_EXTRA 0x415a5552  /* dwExtraInfo: TranslateMessage makes no character */
enum { AZUR_KEY_UP, AZUR_KEY_DOWN, AZUR_KEY_LETTER, AZUR_KEY_DROPPED };
static BYTE azur_key_state[128];
static int azur_im_cache = -1;  /* is a Mac input method active? -1 = ask Cocoa again */
static unsigned int azur_im_time;

/* Asking Cocoa means a round trip to the main thread, so remember the answer. It is reset
 * when the input source changes (macdrv_keyboard_changed) and re-checked every 2 s. */
static BOOL azur_using_input_method(unsigned int now)
{
    if (azur_im_cache < 0 || now - azur_im_time > 2000)
    {
        azur_im_cache = macdrv_using_input_method();
        azur_im_time = now;
    }
    return azur_im_cache;
}

static void azur_send_key_no_char(HWND hwnd, WORD vkey, WORD scan, DWORD flags, unsigned int time)
{
    INPUT input;

    memset(&input, 0, sizeof(input));
    input.type           = INPUT_KEYBOARD;
    input.ki.wVk         = vkey;
    input.ki.wScan       = scan & 0xff;
    input.ki.dwFlags     = flags;
    input.ki.time        = time;
    input.ki.dwExtraInfo = AZUR_IME_EXTRA;
    NtUserSendHardwareInput(hwnd, 0, &input, 0);
}

void macdrv_azur_send_text(HWND hwnd, const WCHAR *text, int len, unsigned int time)
{
    INPUT input;
    int i;

    for (i = 0; i < len; i++)
    {
        memset(&input, 0, sizeof(input));
        input.type          = INPUT_KEYBOARD;
        input.ki.wScan      = text[i];
        input.ki.dwFlags    = KEYEVENTF_UNICODE;
        input.ki.time       = time;
        NtUserSendHardwareInput(hwnd, 0, &input, 0);
        input.ki.dwFlags    = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
        NtUserSendHardwareInput(hwnd, 0, &input, 0);
    }
}

static BOOL azur_ime_fallback_key(HWND hwnd, const macdrv_event *event, WORD vkey, WORD scan, DWORD flags)
{
    unsigned int keyc = event->key.keycode;
    WCHAR text[64];
    bool consumed = false;
    HWND focus;
    int len;

    if (keyc >= ARRAY_SIZE(azur_key_state)) return FALSE;
    if (event->type == KEY_RELEASE)
    {
        BYTE state = azur_key_state[keyc];
        azur_key_state[keyc] = AZUR_KEY_UP;
        return state == AZUR_KEY_DROPPED;  /* the input method used its key press */
    }
    if (!azur_ime_fallback) return FALSE;

    /* Auto-repeat of a letter the input method used (holding W to move): send the key
     * press again without a character and without asking the input method. */
    if (azur_key_state[keyc] == AZUR_KEY_LETTER)
    {
        azur_send_key_no_char(hwnd, vkey, scan, flags, event->key.time_ms);
        return TRUE;
    }
    azur_key_state[keyc] = AZUR_KEY_DOWN;

    switch (vkey)
    {
    case VK_SHIFT: case VK_LSHIFT: case VK_RSHIFT:
    case VK_CONTROL: case VK_LCONTROL: case VK_RCONTROL:
    case VK_MENU: case VK_LMENU: case VK_RMENU:
    case VK_LWIN: case VK_RWIN: case VK_CAPITAL: case VK_APPS:
        return FALSE;
    }
    if (event->key.modifiers & (NX_CONTROLMASK | NX_COMMANDMASK | NX_ALTERNATEMASK)) return FALSE;
    if (!(focus = get_focus())) focus = hwnd;
    if (!focus || NtUserGetWindowInputContext(focus)) return FALSE;  /* normal IME path */
    if (vkey == VK_ESCAPE)
    {
        /* Escape always goes to the game (menus, closing chat). Moving with WASD in Korean mode
         * leaves an invisible syllable in the input method, which would otherwise use up Escape
         * to cancel it; drop that syllable instead, like a Windows IME does on Escape. */
        if (azur_im_cache > 0) macdrv_clear_ime_text();
        return FALSE;
    }
    if (!azur_using_input_method(event->key.time_ms)) return FALSE;

    len = macdrv_azur_ime_compose_key(keyc, (unsigned int)event->key.modifiers, text, ARRAY_SIZE(text), &consumed);
    TRACE_(key)("ime-fallback: keyc %u vkey %#x consumed %d text %s\n", keyc, vkey, consumed,
                debugstr_wn(text, len));
    if (len > 0) macdrv_azur_send_text(hwnd, text, len, event->key.time_ms);
    if (!consumed) return FALSE;  /* send the key as usual, after the committed text */

    switch (vkey)
    {
    case VK_BACK: case VK_DELETE: case VK_RETURN: case VK_TAB:
    case VK_LEFT: case VK_RIGHT: case VK_UP: case VK_DOWN:
    case VK_HOME: case VK_END: case VK_PRIOR: case VK_NEXT:
        /* e.g. Backspace inside a syllable: the game never saw that syllable */
        azur_key_state[keyc] = AZUR_KEY_DROPPED;
        return TRUE;
    }

    /* Letter keys: keep the key press for game controls, but no character for it. */
    azur_key_state[keyc] = AZUR_KEY_LETTER;
    azur_send_key_no_char(hwnd, vkey, scan, flags, event->key.time_ms);
    return TRUE;
}


''', "static BOOL azur_ime_fallback_key(")

patch("dlls/winemac.drv/keyboard.c", "ime-fallback hook",
      "    if (scan & 0x100)               flags |= KEYEVENTF_EXTENDEDKEY;\n\n"
      "    macdrv_send_keyboard_input(hwnd, vkey, scan & 0xff, flags, event->key.time_ms);\n",
      "    if (scan & 0x100)               flags |= KEYEVENTF_EXTENDEDKEY;\n\n"
      "    if (azur_ime_fallback_key(hwnd, event, vkey, scan, flags)) return;\n\n"
      "    macdrv_send_keyboard_input(hwnd, vkey, scan & 0xff, flags, event->key.time_ms);\n")

patch("dlls/winemac.drv/keyboard.c", "ime-fallback input source changed",
      "    struct macdrv_thread_data *thread_data = macdrv_thread_data();\n\n"
      "    TRACE(\"new keyboard layout uchr data %p, type %u, iso %d\\n\", event->keyboard_changed.uchr,\n",
      "    struct macdrv_thread_data *thread_data = macdrv_thread_data();\n\n"
      "    azur_im_cache = -1;  /* azur-promilia-launcher ime-fallback: input source changed */\n"
      "    memset(azur_key_state, 0, sizeof(azur_key_state));\n\n"
      "    TRACE(\"new keyboard layout uchr data %p, type %u, iso %d\\n\", event->keyboard_changed.uchr,\n")

patch("dlls/win32u/message.c", "ime-fallback no char",
      "    if (msg->message != WM_KEYDOWN && msg->message != WM_SYSKEYDOWN) return TRUE;\n\n",
      "    if (msg->message != WM_KEYDOWN && msg->message != WM_SYSKEYDOWN) return TRUE;\n\n"
      "    /* azur-promilia-launcher ime-fallback: winemac.drv already sent this key's text */\n"
      "    if (NtUserGetThreadInfo()->message_extra == 0x415a5552 && msg->wParam != VK_PACKET) return TRUE;\n\n")

# ---------------------------------------------------------------- 4. game-mode
# The loader carries an Info.plist inside its binary (__TEXT,__info_plist); macOS reads the app's
# category from it. Mark Wine processes as games so macOS Game Mode can turn on in full screen.
patch("loader/wine_info.plist.in", "game-mode category",
      "    <key>LSUIElement</key>\n",
      "    <key>LSApplicationCategoryType</key>\n"
      "    <string>public.app-category.games</string><!-- azur-promilia-launcher: macOS Game Mode -->\n"
      "    <key>LSSupportsGameMode</key>\n"
      "    <true/>\n"
      "    <key>LSUIElement</key>\n")

# ---------------------------------------------------------------- 5. app-bundle
# CrossOver starts each Windows program through a hard link to the loader named after the .exe
# (CW HACK 22144), but only when WINEDLLPATH is set, and the link is a bare file, so macOS
# (LaunchServices) registers the process with no bundle at all and can't tell it's a game.
# Put the link inside a small app bundle with its own Info.plist (game category, Game Mode) and
# an ntdll.so link next to it so the loader still finds ntdll, and always use it.
patch("dlls/ntdll/unix/loader.c", "app-bundle link",
      """static char *create_preloader_link(const char *wineloader_path, const char *exe_name)
{
    struct stat st;
    char *linkpath = create_tempdir(wineloader_path);

    if (!linkpath)
        return NULL;

    if (strlcat(linkpath, exe_name, MAX_PATH) >= MAX_PATH)
        goto fail;

    /* If the link already exists, use it (if it's in this dir, it points to the right place). */
    if (!stat(linkpath, &st))
        return linkpath;
""",
      """/* azur-promilia-launcher app-bundle: see runtime/patches/apply.py */
static void azur_write_bundle_plist(const char *path, const char *name)
{
    char *tmp = NULL;
    FILE *f;

    if (asprintf(&tmp, "%s.%d", path, (int)getpid()) < 0) return;
    if ((f = fopen(tmp, "w")))
    {
        fprintf(f, "<?xml version=\\"1.0\\" encoding=\\"UTF-8\\"?>\\n"
                   "<!DOCTYPE plist PUBLIC \\"-//Apple//DTD PLIST 1.0//EN\\" \\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\\">\\n"
                   "<plist version=\\"1.0\\">\\n<dict>\\n"
                   "    <key>CFBundleExecutable</key>\\n    <string>%s</string>\\n"
                   "    <key>CFBundleIdentifier</key>\\n    <string>io.github.selcore.azur-wine.%s</string>\\n"
                   "    <key>CFBundleName</key>\\n    <string>%s</string>\\n"
                   "    <key>CFBundleInfoDictionaryVersion</key>\\n    <string>6.0</string>\\n"
                   "    <key>CFBundlePackageType</key>\\n    <string>APPL</string>\\n"
                   "    <key>NSPrincipalClass</key>\\n    <string>WineApplication</string>\\n"
                   "    <key>LSApplicationCategoryType</key>\\n    <string>public.app-category.games</string>\\n"
                   "    <key>LSSupportsGameMode</key>\\n    <true/>\\n"
                   "    <key>LSUIElement</key>\\n    <string>1</string>\\n"
                   "</dict>\\n</plist>\\n", name, name, name);
        fclose(f);
        if (rename(tmp, path)) unlink(tmp);
    }
    free(tmp);
}

static char *azur_create_bundle_link(const char *wineloader_path, const char *exe_name)
{
    char *tempdir = create_tempdir(wineloader_path), *dir = NULL, *linkpath = NULL, *str = NULL, *p;
    char name[96];
    struct stat st;
    size_t i, n = 0;

    if (!tempdir) return NULL;
    for (i = 0; exe_name[i] && n < sizeof(name) - 1; i++)
    {
        char c = exe_name[i];
        name[n++] = ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-') ? c : '-';
    }
    name[n] = 0;
    if (!n || asprintf(&dir, "%s%s.app/Contents/MacOS", tempdir, name) < 0 ||
        asprintf(&linkpath, "%s/%s", dir, name) < 0)
        goto fail;
    /* If the link already exists, use it (if it's in this dir, it points to the right place). */
    if (!stat(linkpath, &st)) goto done;

    if ((p = strstr(dir, "/Contents/MacOS")))
    {
        *p = 0; mkdir(dir, 0700);
        *p = '/'; p[sizeof("/Contents") - 1] = 0; mkdir(dir, 0700);
        if (asprintf(&str, "%s/Info.plist", dir) >= 0) azur_write_bundle_plist(str, name);
        free(str); str = NULL;
        p[sizeof("/Contents") - 1] = '/'; mkdir(dir, 0700);
    }
    /* the loader looks for ntdll.so next to itself */
    if (asprintf(&str, "%s", wineloader_path) >= 0 && (p = strrchr(str, '/')))
    {
        char *ntdll = NULL, *dst = NULL;
        *p = 0;
        if (asprintf(&ntdll, "%s/ntdll.so", str) >= 0 && asprintf(&dst, "%s/ntdll.so", dir) >= 0)
            symlink(ntdll, dst);
        free(ntdll); free(dst);
    }
    if (link(wineloader_path, linkpath) && symlink(wineloader_path, linkpath)) goto fail;

done:
    free(str); free(dir); free(tempdir);
    return linkpath;
fail:
    free(str); free(dir); free(tempdir); free(linkpath);
    return NULL;
}

static char *create_preloader_link(const char *wineloader_path, const char *exe_name)
{
    struct stat st;
    char *linkpath;

    if (!getenv("AZUR_NO_APP_BUNDLE") && (linkpath = azur_create_bundle_link(wineloader_path, exe_name)))
        return linkpath;

    if (!(linkpath = create_tempdir(wineloader_path)))
        return NULL;

    if (strlcat(linkpath, exe_name, MAX_PATH) >= MAX_PATH)
        goto fail;

    /* If the link already exists, use it (if it's in this dir, it points to the right place). */
    if (!stat(linkpath, &st))
        return linkpath;
""")

patch("dlls/ntdll/unix/loader.c", "app-bundle always",
      """    if (getenv("WINEDLLPATH"))
        replace_wineloader_path_with_link( &(argv[1]), image_path );""",
      """    if (getenv("WINEDLLPATH") || !getenv("AZUR_NO_APP_BUNDLE"))  /* azur app-bundle: ntdll.so is linked next to it */
        replace_wineloader_path_with_link( &(argv[1]), image_path );""")

# ---------------------------------------------------------------- 6. fd-poll-guard
patch("server/fd.c", "fd-poll-guard",
      """    int user = fd->poll_index;
    assert( poll_users[user] == fd );

    set_fd_epoll_events( fd, user, events );""",
      """    int user = fd->poll_index;

    /* azur fd-poll-guard: pseudo fds (devices, pipes, sockets not set up yet) are not in the poll
     * array (poll_index -1). Asserting here takes the whole wineserver down; there is nothing to poll. */
    if (user < 0 || user >= nb_users || poll_users[user] != fd)
    {
        static int warned;
        if (!warned++)
            fprintf( stderr, "wineserver: set_fd_events: fd %p is not polled (index %d), ignored\\n", fd, user );
        return;
    }

    set_fd_epoll_events( fd, user, events );""")

# ---------------------------------------------------------------- 8. audio-follow-default
insert_before("dlls/winecoreaudio.drv/coreaudio.c", "audio-follow-default helper",
              "static AudioComponentInstance get_audiounit(EDataFlow dataflow, AudioDeviceID adevid)",
              r"""/* azur audio-follow-default: playback on the Mac's default output follows the default when the user
 * switches output devices (see runtime/patches/apply.py in azur-promilia-launcher). */
static BOOL azur_follows_default_output(EDataFlow dataflow, AudioDeviceID adevid)
{
    const AudioObjectPropertyAddress addr =
    {
        .mSelector = kAudioHardwarePropertyDefaultOutputDevice,
        .mScope = kAudioObjectPropertyScopeGlobal,
        .mElement = kAudioObjectPropertyElementMain,
    };
    const char *env = getenv("WINE_COREAUDIO_FOLLOW_DEFAULT");
    AudioDeviceID def = kAudioObjectUnknown;
    UInt32 size = sizeof(def);

    if (dataflow != eRender || (env && *env == '0')) return FALSE;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &def) != noErr) return FALSE;
    return def != kAudioObjectUnknown && def == adevid;
}

""", "azur_follows_default_output(EDataFlow dataflow")

patch("dlls/winecoreaudio.drv/coreaudio.c", "audio-follow-default unit",
      """    AudioComponentDescription desc;
    OSStatus sc;

    memset(&desc, 0, sizeof(desc));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_HALOutput;
""",
      """    AudioComponentDescription desc;
    OSStatus sc;
    BOOL follow_default = azur_follows_default_output(dataflow, adevid);  /* azur audio-follow-default */

    memset(&desc, 0, sizeof(desc));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = follow_default ? kAudioUnitSubType_DefaultOutput : kAudioUnitSubType_HALOutput;
""")

patch("dlls/winecoreaudio.drv/coreaudio.c", "audio-follow-default device",
      """    sc = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &adevid, sizeof(adevid));
    if(sc != noErr){
        WARN("Couldn't set audio unit device\\n");
        AudioComponentInstanceDispose(unit);
        return NULL;
    }

    return unit;
}""",
      """    if(follow_default){  /* azur audio-follow-default: the DefaultOutput unit picks the device itself */
        TRACE("device %u is the default output, following the default\\n", (unsigned int)adevid);
        return unit;
    }

    sc = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global, 0, &adevid, sizeof(adevid));
    if(sc != noErr){
        WARN("Couldn't set audio unit device\\n");
        AudioComponentInstanceDispose(unit);
        return NULL;
    }

    return unit;
}""")

# ---------------------------------------------------------------- 9. semaphore-reuse
insert_before("dlls/ntdll/unix/sync.c", "semaphore-reuse helpers",
              "/******************************************************************************\n *              NtCreateSemaphore (NTDLL.@)",
              r"""/* azur semaphore-reuse: see runtime/patches/apply.py (9) in azur-promilia-launcher.
 * A semaphore created unnamed with count 0 is "fresh" until anything other than NtClose uses its handle.
 * NtClose parks a fresh one instead of closing it, and NtCreateSemaphore hands parked ones out again.
 * Lock-free (compare-and-swap only): a thread can be suspended by a signal at any point. */
#define AZUR_SEM_HANDLES 0x100000   /* handle values are multiples of 4 below this */
#define AZUR_SEM_POOL    16
enum { AZUR_SEM_NONE, AZUR_SEM_FRESH, AZUR_SEM_PARKED };
static unsigned char azur_sem_state[AZUR_SEM_HANDLES / 4];
static ACCESS_MASK azur_sem_access[AZUR_SEM_HANDLES / 4];
static LONG azur_sem_max[AZUR_SEM_HANDLES / 4];
static ULONG_PTR azur_sem_pool[AZUR_SEM_POOL];

static BOOL azur_sem_enabled(void)
{
    static int enabled = -1;
    if (enabled < 0)
    {
        const char *env = getenv( "WINE_AZUR_SEMAPHORE_REUSE" );
        enabled = !(env && env[0] == '0');
    }
    return enabled;
}

static int azur_sem_index( HANDLE handle )
{
    ULONG_PTR h = (ULONG_PTR)handle;
    if (!h || (h & 3) || h >= AZUR_SEM_HANDLES) return -1;
    return h / 4;
}

/* Any use of a handle other than closing it. A parked handle is closed as far as the program knows;
 * a fresh one is no longer known to be untouched. */
NTSTATUS azur_sem_touch( HANDLE handle )
{
    int i = azur_sem_index( handle );
    unsigned char state;

    if (i < 0) return STATUS_SUCCESS;
    for (;;)
    {
        state = __atomic_load_n( &azur_sem_state[i], __ATOMIC_ACQUIRE );
        if (state == AZUR_SEM_NONE) return STATUS_SUCCESS;
        if (state == AZUR_SEM_PARKED) return STATUS_INVALID_HANDLE;
        if (__atomic_compare_exchange_n( &azur_sem_state[i], &state, AZUR_SEM_NONE, FALSE,
                                         __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE ))
            return STATUS_SUCCESS;
    }
}

/* NtClose: park a fresh semaphore. STATUS_NOT_IMPLEMENTED means close it normally. */
NTSTATUS azur_sem_close( HANDLE handle )
{
    int i = azur_sem_index( handle ), k;
    unsigned char state = AZUR_SEM_FRESH;
    struct inproc_sync *sync;

    if (i < 0) return STATUS_NOT_IMPLEMENTED;
    switch (__atomic_load_n( &azur_sem_state[i], __ATOMIC_ACQUIRE ))
    {
    case AZUR_SEM_NONE:   return STATUS_NOT_IMPLEMENTED;
    case AZUR_SEM_PARKED: return STATUS_INVALID_HANDLE;
    }
    if ((sync = get_cached_inproc_sync( handle )))   /* it was used in-process after all */
    {
        release_inproc_sync( sync );
        azur_sem_touch( handle );
        return STATUS_NOT_IMPLEMENTED;
    }
    if (!__atomic_compare_exchange_n( &azur_sem_state[i], &state, AZUR_SEM_PARKED, FALSE,
                                      __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE ))
        return state == AZUR_SEM_PARKED ? STATUS_INVALID_HANDLE : STATUS_NOT_IMPLEMENTED;
    for (k = 0; k < AZUR_SEM_POOL; k++)
    {
        ULONG_PTR empty = 0;
        if (__atomic_compare_exchange_n( &azur_sem_pool[k], &empty, (ULONG_PTR)handle, FALSE,
                                         __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE ))
            return STATUS_SUCCESS;
    }
    /* pool full: close it for real */
    __atomic_store_n( &azur_sem_state[i], AZUR_SEM_NONE, __ATOMIC_RELEASE );
    return STATUS_NOT_IMPLEMENTED;
}

static BOOL azur_sem_plain_attr( const OBJECT_ATTRIBUTES *attr )
{
    if (!attr) return TRUE;
    if (attr->RootDirectory || attr->SecurityDescriptor) return FALSE;
    if (attr->ObjectName && attr->ObjectName->Length) return FALSE;
    return !(attr->Attributes & ~(OBJ_OPENIF | OBJ_CASE_INSENSITIVE));
}

/* NtCreateSemaphore: a parked semaphore with the same access and maximum, or 0 */
static HANDLE azur_sem_unpark( ACCESS_MASK access, LONG max )
{
    int k, i;
    for (k = 0; k < AZUR_SEM_POOL; k++)
    {
        ULONG_PTR h = __atomic_load_n( &azur_sem_pool[k], __ATOMIC_ACQUIRE );
        if (!h || (i = azur_sem_index( (HANDLE)h )) < 0) continue;
        if (azur_sem_access[i] != access || azur_sem_max[i] != max) continue;
        if (!__atomic_compare_exchange_n( &azur_sem_pool[k], &h, 0, FALSE, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE ))
            continue;
        __atomic_store_n( &azur_sem_state[i], AZUR_SEM_FRESH, __ATOMIC_RELEASE );
        return (HANDLE)h;
    }
    return 0;
}

static void azur_sem_created( HANDLE handle, ACCESS_MASK access, LONG max )
{
    int i = azur_sem_index( handle );
    if (i < 0) return;
    azur_sem_access[i] = access;
    azur_sem_max[i] = max;
    __atomic_store_n( &azur_sem_state[i], AZUR_SEM_FRESH, __ATOMIC_RELEASE );
}


""", "azur semaphore-reuse: see runtime/patches/apply.py (9)")

patch("dlls/ntdll/unix/sync.c", "semaphore-reuse create",
      """    *handle = 0;
    if (max <= 0 || initial < 0 || initial > max) return STATUS_INVALID_PARAMETER;
    if ((ret = alloc_object_attributes( attr, &objattr, &len ))) return ret;

    SERVER_START_REQ( create_semaphore )
    {
        req->access  = access;
        req->initial = initial;
        req->max     = max;
        wine_server_add_data( req, objattr, len );
        ret = wine_server_call( req );
        *handle = wine_server_ptr_handle( reply->handle );
    }
    SERVER_END_REQ;

    free( objattr );
    return ret;
}""",
      """    *handle = 0;
    if (max <= 0 || initial < 0 || initial > max) return STATUS_INVALID_PARAMETER;
    poolable = azur_sem_enabled() && !initial && azur_sem_plain_attr( attr );  /* azur semaphore-reuse */
    if (poolable && (*handle = azur_sem_unpark( access, max ))) return STATUS_SUCCESS;
    if ((ret = alloc_object_attributes( attr, &objattr, &len ))) return ret;

    SERVER_START_REQ( create_semaphore )
    {
        req->access  = access;
        req->initial = initial;
        req->max     = max;
        wine_server_add_data( req, objattr, len );
        ret = wine_server_call( req );
        *handle = wine_server_ptr_handle( reply->handle );
    }
    SERVER_END_REQ;

    free( objattr );
    if (!ret && poolable) azur_sem_created( *handle, access, max );
    return ret;
}""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse create locals",
      """    unsigned int ret;
    data_size_t len;
    struct object_attributes *objattr;

    TRACE( "access %#x, name %s, initial %d, max %d\\n", access,""",
      """    unsigned int ret;
    data_size_t len;
    struct object_attributes *objattr;
    BOOL poolable;

    TRACE( "access %#x, name %s, initial %d, max %d\\n", access,""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse query",
      """    if (len != sizeof(SEMAPHORE_BASIC_INFORMATION)) return STATUS_INFO_LENGTH_MISMATCH;
""",
      """    if (len != sizeof(SEMAPHORE_BASIC_INFORMATION)) return STATUS_INFO_LENGTH_MISMATCH;
    if ((ret = azur_sem_touch( handle ))) return ret;  /* azur semaphore-reuse */
""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse release",
      """    TRACE( "handle %p, count %u, prev_count %p\\n", handle, count, previous );

    if ((ret = inproc_release_semaphore( handle, count, previous )) != STATUS_NOT_IMPLEMENTED)""",
      """    TRACE( "handle %p, count %u, prev_count %p\\n", handle, count, previous );

    if ((ret = azur_sem_touch( handle ))) return ret;  /* azur semaphore-reuse */
    if ((ret = inproc_release_semaphore( handle, count, previous )) != STATUS_NOT_IMPLEMENTED)""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse wait multiple",
      """        if (is_pseudo_handle( handles[i] )) return STATUS_INVALID_HANDLE;
    }
""",
      """        if (is_pseudo_handle( handles[i] )) return STATUS_INVALID_HANDLE;
        if ((ret = azur_sem_touch( handles[i] ))) return ret;  /* azur semaphore-reuse */
    }
""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse wait single",
      """    TRACE( "handle %p, alertable %u, timeout %s\\n", handle, alertable, debugstr_timeout(timeout) );

    if ((ret = inproc_wait( 1, &handle, WaitAny, alertable, timeout )) != STATUS_NOT_IMPLEMENTED)""",
      """    TRACE( "handle %p, alertable %u, timeout %s\\n", handle, alertable, debugstr_timeout(timeout) );

    if ((ret = azur_sem_touch( handle ))) return ret;  /* azur semaphore-reuse */
    if ((ret = inproc_wait( 1, &handle, WaitAny, alertable, timeout )) != STATUS_NOT_IMPLEMENTED)""")
patch("dlls/ntdll/unix/sync.c", "semaphore-reuse signal and wait",
      """    if (!signal) return STATUS_INVALID_HANDLE;

    if ((ret = inproc_signal_and_wait( signal, wait, alertable, timeout )) != STATUS_NOT_IMPLEMENTED)""",
      """    if (!signal) return STATUS_INVALID_HANDLE;
    if ((ret = azur_sem_touch( signal )) || (ret = azur_sem_touch( wait ))) return ret;  /* azur semaphore-reuse */

    if ((ret = inproc_signal_and_wait( signal, wait, alertable, timeout )) != STATUS_NOT_IMPLEMENTED)""")
patch("dlls/ntdll/unix/unix_private.h", "semaphore-reuse declarations",
      "extern void close_inproc_sync( HANDLE handle );\n",
      "extern void close_inproc_sync( HANDLE handle );\n"
      "extern NTSTATUS azur_sem_touch( HANDLE handle );  /* azur semaphore-reuse */\n"
      "extern NTSTATUS azur_sem_close( HANDLE handle );\n")
patch("dlls/ntdll/unix/server.c", "semaphore-reuse close",
      """    if (HandleToLong( handle ) >= ~5 && HandleToLong( handle ) <= ~0)
        return STATUS_SUCCESS;

    /* hold fd_cache_mutex""",
      """    if (HandleToLong( handle ) >= ~5 && HandleToLong( handle ) <= ~0)
        return STATUS_SUCCESS;

    if ((ret = azur_sem_close( handle )) != STATUS_NOT_IMPLEMENTED) return ret;  /* azur semaphore-reuse */

    /* hold fd_cache_mutex""")
patch("dlls/ntdll/unix/server.c", "semaphore-reuse duplicate",
      """    if (dest) *dest = 0;

    if ((options & DUPLICATE_CLOSE_SOURCE) && source_process != NtCurrentProcess())""",
      """    if (dest) *dest = 0;
    if (source_process == NtCurrentProcess() && (ret = azur_sem_touch( source ))) return ret;  /* azur semaphore-reuse */

    if ((options & DUPLICATE_CLOSE_SOURCE) && source_process != NtCurrentProcess())""")
patch("dlls/ntdll/unix/server.c", "semaphore-reuse compare",
      """NTSTATUS WINAPI NtCompareObjects( HANDLE first, HANDLE second )
{
    unsigned int status;
""",
      """NTSTATUS WINAPI NtCompareObjects( HANDLE first, HANDLE second )
{
    unsigned int status;

    if ((status = azur_sem_touch( first )) || (status = azur_sem_touch( second ))) return status;  /* azur semaphore-reuse */
""")
patch("dlls/ntdll/unix/file.c", "semaphore-reuse query object",
      """    TRACE("(%p,0x%08x,%p,0x%08x,%p)\\n", handle, info_class, ptr, len, used_len);

    if (used_len) *used_len = 0;
""",
      """    TRACE("(%p,0x%08x,%p,0x%08x,%p)\\n", handle, info_class, ptr, len, used_len);

    if (used_len) *used_len = 0;
    if ((status = azur_sem_touch( handle ))) return status;  /* azur semaphore-reuse */
""")
patch("dlls/ntdll/unix/file.c", "semaphore-reuse set object info",
      """    TRACE("(%p,0x%08x,%p,0x%08x)\\n", handle, info_class, ptr, len);

    switch (info_class)
    {
    case ObjectHandleFlagInformation:""",
      """    TRACE("(%p,0x%08x,%p,0x%08x)\\n", handle, info_class, ptr, len);

    if ((status = azur_sem_touch( handle ))) return status;  /* azur semaphore-reuse */
    switch (info_class)
    {
    case ObjectHandleFlagInformation:""")

# ---------------------------------------------------------------- 10. virtual-lock-bounce
patch("dlls/ntdll/unix/virtual.c", "virtual-lock-bounce helper",
      """/***********************************************************************
 *           virtual_locked_server_call
 */
unsigned int virtual_locked_server_call( void *req_ptr )
{""",
      """/* azur-promilia-launcher: virtual-lock-bounce (see runtime/patches/apply.py) */
#define AZUR_BOUNCE_SIZE 4096

static BOOL azur_bounce_enabled(void)
{
    static int enabled = -1;

    if (enabled < 0)
    {
        const char *env = getenv( "WINE_AZUR_VIRTUAL_BOUNCE" );
        enabled = (env && env[0] == '1');
    }
    return enabled;
}

/***********************************************************************
 *           virtual_locked_server_call
 */
unsigned int virtual_locked_server_call( void *req_ptr )
{""")
patch("dlls/ntdll/unix/virtual.c", "virtual-lock-bounce",
      """    if (!size) return wine_server_call( req_ptr );

    server_enter_uninterrupted_section( &virtual_mutex, &sigset );
    if (!(ret = check_write_access( addr, size, &has_write_watch )))
    {
        ret = server_call_unlocked( req );""",
      """    if (!size) return wine_server_call( req_ptr );

    if (size <= AZUR_BOUNCE_SIZE && azur_bounce_enabled())  /* azur virtual-lock-bounce */
    {
        /* Small reply: read it into a local buffer so the virtual mutex is not held across the
         * round trip to wineserver, then copy it out under the mutex. */
        char buffer[AZUR_BOUNCE_SIZE];
        data_size_t reply_size;
        unsigned int status;

        server_enter_uninterrupted_section( &virtual_mutex, &sigset );
        ret = check_write_access( addr, size, &has_write_watch );
        if (!ret && has_write_watch) mprotect_range( addr, size, 0, 0 );  /* watches back on until the copy */
        mutex_unlock( &virtual_mutex );  /* signals stay blocked for the server call */
        if (ret)
        {
            memset( &req->u.reply, 0, sizeof(req->u.reply) );
            pthread_sigmask( SIG_SETMASK, &sigset, NULL );
            return ret;
        }
        req->reply_data = buffer;
        ret = server_call_unlocked( req );
        req->reply_data = addr;
        if ((reply_size = wine_server_reply_size( req )))
        {
            has_write_watch = FALSE;
            mutex_lock( &virtual_mutex );
            if (!(status = check_write_access( addr, size, &has_write_watch )))
            {
                memcpy( addr, buffer, reply_size );
                if (has_write_watch) update_write_watches( addr, size, reply_size );
            }
            else ret = status;  /* the buffer was unmapped or protected during the call */
            mutex_unlock( &virtual_mutex );
        }
        pthread_sigmask( SIG_SETMASK, &sigset, NULL );
        return ret;
    }

    server_enter_uninterrupted_section( &virtual_mutex, &sigset );
    if (!(ret = check_write_access( addr, size, &has_write_watch )))
    {
        ret = server_call_unlocked( req );""")

# ---------------------------------------------------------------- 11. hid-rate-limit
patch("dlls/winebus.sys/bus_iohid.c", "hid-rate-limit state",
      """struct iohid_device
{
    struct unix_device unix_device;
    IOHIDDeviceRef device;
    uint8_t *buffer;
};""",
      """struct iohid_device
{
    struct unix_device unix_device;
    IOHIDDeviceRef device;
    uint8_t *buffer;
    /* azur hid-rate-limit: the newest input report that is waiting for its turn */
    uint8_t *azur_pending;
    CFIndex azur_pending_len, azur_pending_cap;
    uint32_t azur_pending_id;
    uint64_t azur_last_ns;
};""")

patch("dlls/winebus.sys/bus_iohid.c", "hid-rate-limit",
      """static void handle_IOHIDDeviceIOHIDReportCallback(void *context,
        IOReturn result, void *sender, IOHIDReportType type,
        uint32_t reportID, uint8_t *report, CFIndex report_length)
{
    struct unix_device *iface = (struct unix_device *)context;
    bus_event_queue_input_report(&event_queue, iface, report, report_length);
}""",
      """/* azur-promilia-launcher: hid-rate-limit (see runtime/patches/apply.py) */
#include <time.h>

static uint64_t azur_report_interval_ns(void)
{
    static int64_t interval = -1;

    if (interval < 0)
    {
        const char *env = getenv("WINE_AZUR_HID_MAX_HZ");
        int hz = env ? atoi(env) : 0;
        interval = (hz >= 10 && hz <= 1000) ? 1000000000ll / hz : 0;
    }
    return interval;
}

/* send the waiting reports whose turn has come (IOHID thread, iohid_cs held) */
static void azur_flush_pending_reports(void)
{
    uint64_t interval = azur_report_interval_ns(), now;
    struct iohid_device *impl;

    if (!interval) return;
    now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    LIST_FOR_EACH_ENTRY(impl, &device_list, struct iohid_device, unix_device.entry)
    {
        if (!impl->azur_pending_len || now - impl->azur_last_ns < interval) continue;
        bus_event_queue_input_report(&event_queue, &impl->unix_device, impl->azur_pending, impl->azur_pending_len);
        impl->azur_pending_len = 0;
        impl->azur_last_ns = now;
    }
}

/* seconds until the earliest waiting report is due (IOHID thread, iohid_cs held) */
static double azur_next_flush_delay(void)
{
    uint64_t interval = azur_report_interval_ns(), now, due, soonest = ~(uint64_t)0;
    struct iohid_device *impl;

    if (!interval) return 10;
    LIST_FOR_EACH_ENTRY(impl, &device_list, struct iohid_device, unix_device.entry)
    {
        if (!impl->azur_pending_len) continue;
        due = impl->azur_last_ns + interval;
        if (due < soonest) soonest = due;
    }
    if (soonest == ~(uint64_t)0) return 10;
    now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return soonest > now ? (soonest - now) / 1e9 : 0;
}

static void handle_IOHIDDeviceIOHIDReportCallback(void *context,
        IOReturn result, void *sender, IOHIDReportType type,
        uint32_t reportID, uint8_t *report, CFIndex report_length)
{
    struct unix_device *iface = (struct unix_device *)context;
    struct iohid_device *impl = impl_from_unix_device(iface);
    uint64_t interval = azur_report_interval_ns(), now;

    if (interval && impl->azur_pending && report_length > 0 && report_length <= impl->azur_pending_cap)
    {
        now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (impl->azur_pending_len && impl->azur_pending_id != reportID)
        {
            /* another kind of report: the waiting one goes out first, in order */
            bus_event_queue_input_report(&event_queue, iface, impl->azur_pending, impl->azur_pending_len);
            impl->azur_pending_len = 0;
            impl->azur_last_ns = now;
        }
        if (now - impl->azur_last_ns < interval)
        {
            /* too soon: keep only the newest; azur_flush_pending_reports sends it when it is due */
            memcpy(impl->azur_pending, report, report_length);
            impl->azur_pending_len = report_length;
            impl->azur_pending_id = reportID;
            return;
        }
        impl->azur_pending_len = 0;
        impl->azur_last_ns = now;
    }
    bus_event_queue_input_report(&event_queue, iface, report, report_length);
}""")

patch("dlls/winebus.sys/bus_iohid.c", "hid-rate-limit buffer",
      """    impl->buffer = malloc(length);

    IOHIDDeviceRegisterInputReportCallback(impl->device, impl->buffer, length, handle_IOHIDDeviceIOHIDReportCallback, iface);""",
      """    impl->buffer = malloc(length);
    impl->azur_pending = malloc(length);  /* azur hid-rate-limit (never freed, like buffer) */
    impl->azur_pending_cap = impl->azur_pending ? length : 0;
    impl->azur_pending_len = 0;
    impl->azur_last_ns = 0;

    IOHIDDeviceRegisterInputReportCallback(impl->device, impl->buffer, length, handle_IOHIDDeviceIOHIDReportCallback, iface);""")

patch("dlls/winebus.sys/bus_iohid.c", "hid-rate-limit flush",
      """        pthread_mutex_lock(&iohid_cs);
        ret = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 10, TRUE);
        pthread_mutex_unlock(&iohid_cs);""",
      """        pthread_mutex_lock(&iohid_cs);
        ret = CFRunLoopRunInMode(kCFRunLoopDefaultMode, azur_next_flush_delay(), TRUE);
        azur_flush_pending_reports();  /* azur hid-rate-limit */
        pthread_mutex_unlock(&iohid_cs);""")

# ---------------------------------------------------------------- 12. engine-defaults
patch("dlls/ntdll/unix/loader.c", "engine-defaults",
      """/***********************************************************************
 *           __wine_main
 *
 * Main entry point called by the wine loader.
 */
DECLSPEC_EXPORT void __wine_main( int argc, char *argv[] )
{
    main_argc = argc;
    main_argv = argv;

    init_paths();
""",
      """/* azur-promilia-launcher: engine-defaults (see runtime/patches/apply.py) */
static void azur_load_engine_defaults(void)
{
    char line[512], *path, *eq, *end;
    FILE *f;

    if (!data_dir || getenv( "AZUR_NO_ENGINE_DEFAULTS" )) return;
    path = build_path( data_dir, "azur-engine.env" );
    if ((f = fopen( path, "r" )))
    {
        while (fgets( line, sizeof(line), f ))
        {
            if (line[0] == '#' || !(eq = strchr( line, '=' )) || eq == line) continue;
            end = eq + strlen( eq );
            while (end > eq + 1 && (end[-1] == 10 || end[-1] == 13 || end[-1] == ' ' || end[-1] == 9)) end--;
            *end = 0;
            *eq = 0;
            setenv( line, eq + 1, 0 );  /* whatever the launcher or the user set wins */
        }
        fclose( f );
    }
    free( path );
}

/***********************************************************************
 *           __wine_main
 *
 * Main entry point called by the wine loader.
 */
DECLSPEC_EXPORT void __wine_main( int argc, char *argv[] )
{
    main_argc = argc;
    main_argv = argv;

    init_paths();
    azur_load_engine_defaults();
""")

print("all patches applied")
