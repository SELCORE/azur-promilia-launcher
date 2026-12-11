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
   Measured again for p13 (M5 Pro): the 4% came from `sample` stopping threads that held the mutex.
   A device read holds it only for two short server calls (the read request and get_async_result);
   the long part of a read (wineserver waiting for winedevice, 185-620 us in the game) happens after
   the lock is released (wait_async). With the game's numbers rebuilt in one process (three readers
   at 250 reports a second plus the main thread's own reads, and 1150 commit+decommit pairs a second
   on the main thread; t/vbgame.c), the main thread waited for the mutex 0.21-0.39% of its time
   without this and 0.012% with it, three alternating runs each at two loads. In the game on an
   M2 Air (diag-2, with it, controller at 100 Hz) the main thread waited 0.019%. So at most ~0.06 ms of a 60 FPS
   frame, and nothing without a controller: the test engine no longer turns it on (p13).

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

13. syscall-stats (dlls/ntdll/unix/loader.c, server.c, thread.c, unix_private.h)
   A way to see what Wine itself costs inside a running game without stopping it (macOS `sample`
   freezes a Rosetta process with 180 threads for seconds). Wine's syscall dispatcher already has
   a hook for the +syscall debug channel; with WINE_AZUR_STATS=<absolute directory> every thread
   also counts its system calls there (calls and time per call name) and appends a line to
   <directory>/syscalls.<pid>.log every 5 seconds, plus one line per thread with its macOS thread
   id, Windows thread id and the module its entry point is in. Only program names are written, no
   command line arguments. Unset: nothing is counted and the dispatcher skips the hook (p12).
   Memory calls are also counted by kind and size, reads and writes by size, ioctls and information
   queries by code, plus how long threads wait for the process-wide locks and how many faults Wine
   handles.

14. vprot-range-fast (dlls/ntdll/unix/virtual.c)
   Azur Promilia's main thread commits a 16-32 MB range and decommits it again about 1150 times a
   second (found with 13). macOS does that in 9 us, but Wine added 30 us of its own: it keeps one
   byte per 4 KB page and walked 8000 of them one at a time, twice, with a table lookup and a
   protection calculation for each (set_page_vprot_bits when decommitting, mprotect_range when
   committing). 5.5% of the main thread's time. Both loops now handle a run of bytes at once:
   set_page_vprot_bits works through one table directory at a time, and mprotect_range skips over
   pages whose byte is the same as the page before (same byte, same protection) eight at a time.
   The results are the same; only the bookkeeping is faster (p12).
   Measured again for p13 (decommit.exe: 31 MB, 8 pages touched, 12 busy and 170 idle threads,
   M5 Pro, three runs each, median and range): a commit + decommit pair takes 41.1 us (40.4-41.7)
   on p9, 40.4 us (40.2-40.7) on p13 with the switch off and 27.1 us (25.5-27.2) with it on; the
   commit half goes from 23 us to 11-12 us.
   In the game (p13, M5 Pro, the field, standing still, one 5-minute session each way, median and
   range of the main thread's 60-second pieces): a commit takes 4.3 us (4.1-4.5) with the switch on
   and 9.6 us (9.4-9.9) with it off. A decommit takes the same either way (51.1 us on, 49.5 us off):
   that part is the kernel and Rosetta. At about 900 commits a second this is 0.5% of the main
   thread, 0.05 ms a frame at 90 FPS, and FPS shows no effect: 89.3 (84.0-90.7) on, 91.1
   (88.7-92.4) off. The off session was faster only because the game decommitted 7 times a frame
   instead of 10 in that session. Neither session hung or crashed.
   So from p13 it is opt-in: WINE_AZUR_VPROT_FAST=1 (launcher setting vprot_fast, experimental)
   turns it on; unset or 0 runs Wine's original loops unchanged. The switch is read once in
   virtual_init, because these loops also run inside the fault handler.

15. qpc-user (dlls/ntdll/time.c, dlls/ntdll/unix/loader.c)
   Azur Promilia's main thread calls QueryPerformanceCounter about 187,000 times a second (13, on
   an M2 Air), and Wine answers each call with a system call that reads mach_continuous_time.
   Under Rosetta rdtsc returns exactly that clock in nanoseconds (sleep included), so ntdll can
   work out the same value in user mode as rdtsc / 100.
   Off unless WINE_AZUR_QPC_USER=1, and only in 64-bit processes. At startup the Unix side sets it
   to 0 unless the process runs under Rosetta with a 1/1 timebase and rdtsc reads within 0.1 ms of
   mach_continuous_time. Once a second ntdll compares with the system call; if that is more than
   1 ms ahead (an rdtsc that does not count sleep), the difference is added, so the counter never
   goes back.
   Test programs on an M5 Pro, not the game. One call after every ~5.5 us of work, off and on in
   turn, 4 runs each, median (range) of the runs: on a performance core a call costs 55 ns (48-65)
   with the system call and 12 ns (10-12) with rdtsc; on the slower cores 140 ns (113-142) and
   28 ns (27-29). The values agree with the system call to the 100 ns tick (QPC, system call, QPC:
   none of 200,000 out of order, at the start and after 1 s), never go back within or across four
   threads, and child processes decide the same way. 32-bit processes keep the system call. Under
   that load the process made 913,567 NtQueryPerformanceCounter calls in 5 s with the switch off
   and 5 with it on (13).
   At the game's call rate that is 8 ms a second of the main thread on a performance core (0.8%,
   0.13 ms of a 60 FPS frame) and 21 ms (2.1%) on a slower one. That is below what an FPS A/B can
   show (the game's FPS moves 2% from one run to the next), so no FPS effect is claimed. An
   experiment of the test engine (p13), not of the default one.

16. cef-args (dlls/ntdll/loader.c)
   Nexon Plug 4.1.0.77 (Nexon's install data of 2026-12-09) passes command_line_args_disabled=1 to
   cef_initialize, so Chromium drops the switches the launcher gives it (--in-process-gpu and
   software GL). Its GPU process then draws into a window of the browser process, which the Mac
   driver cannot do (DXMT: "cross-process swapchain not supported yet"), and the Nexon Plug window
   stays black (issue #8, an M1 Pro).
   When NexonPlug.exe's browser process (no --type= switch) loads libcef.dll, the copy of that field
   in CefSettingsTraits::set is made to copy 0. These are the same 12 bytes and the same change as
   CrossOver's CW HACK 19252 for the 32-bit CEF 111 of Ubisoft Connect (23854 does it for Epic's),
   at the place they are in Nexon's CEF 109. The bytes are compared first: another CEF build is left
   as it is, and one line on stderr says so. The file on disk is not changed, and other programs are
   not touched. Nexon Plug is a 32-bit program, so this is in the 32-bit ntdll only; its libcef.dll
   is the same file in 4.1.0.76 and 4.1.0.77.
   On by default, unlike the experiments above: without it Nexon Plug 4.1.0.77 cannot be used.
   WINE_AZUR_CEF_ARGS=0 leaves libcef.dll as it is (p16).
   In a test prefix on an M5 Pro with Nexon Plug 4.1.0.77 and the launcher's switches: as shipped,
   a separate GPU process, the DXMT error above and an empty window; with these three bytes changed
   (xor eax,eax; nop), no GPU process, no error and the login screen.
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

# ---------------------------------------------------------------- 13. syscall-stats
patch("dlls/ntdll/unix/unix_private.h", "syscall-stats decl",
      """extern const char *data_dir;
""",
      """extern const char *data_dir;
extern BOOL azur_stats_enabled(void);  /* azur syscall-stats (runtime/patches/apply.py) */
extern void azur_stats_note( unsigned int kind, unsigned int a, unsigned long long ns );
extern void *azur_stats_virtual_mutex(void);
""")

patch("dlls/ntdll/unix/server.c", "syscall-stats main thread",
      """    thread_data->syscall_trace = TRACE_ON(syscall);

    /* always send the native TEB */""",
      """    thread_data->syscall_trace = TRACE_ON(syscall) || azur_stats_enabled();

    /* always send the native TEB */""")

patch("dlls/ntdll/unix/thread.c", "syscall-stats threads",
      """    thread_data->syscall_trace = TRACE_ON(syscall);
    thread_data->pthread_id = pthread_self();""",
      """    thread_data->syscall_trace = TRACE_ON(syscall) || azur_stats_enabled();
    thread_data->pthread_id = pthread_self();""")

patch("dlls/ntdll/unix/loader.c", "syscall-stats",
      """void trace_syscall( UINT id, ULONG_PTR *args, ULONG len )
{
    UINT idx = (id >> 12) & 3, num = id & 0xfff;
    const char **names = syscall_names[idx];

    if (names && names[num])
""",
      """/* azur-promilia-launcher: syscall-stats (see runtime/patches/apply.py) */
#include <sys/time.h>
#include <time.h>

#define AZUR_STATS_NT    0x400
#define AZUR_STATS_USER  0x800
#define AZUR_STATS_DEPTH 16
#define AZUR_STATS_BUF   0x8000
#define AZUR_STATS_EXTRA 128
#define AZUR_NOTE        0x10000  /* extra keys from azur_stats_note: + kind */

struct azur_call_stat { unsigned int count; unsigned int unused; unsigned long long ns; };
struct azur_extra_stat { unsigned int key, a, b, count; unsigned long long ns; };  /* count 0: free slot */
struct azur_thread_stats
{
    unsigned long long tid, last_dump;
    unsigned int depth;
    UINT ids[AZUR_STATS_DEPTH];
    unsigned long long start[AZUR_STATS_DEPTH];
    ULONG_PTR aux[AZUR_STATS_DEPTH];     /* a pointer argument to look at when the call returns */
    unsigned int aux_a[AZUR_STATS_DEPTH]; /* a flag argument */
    struct azur_extra_stat extra[AZUR_STATS_EXTRA];
    char *buf;
    struct azur_call_stat nt[AZUR_STATS_NT], user[AZUR_STATS_USER];
};

static int azur_stats_fd = -2;  /* -2: not looked at yet, -1: off */
static __thread struct azur_thread_stats *azur_stats;
/* calls that are also counted by size, flags or class */
static int azur_id_alloc = -1, azur_id_free = -1, azur_id_protect = -1, azur_id_read = -1, azur_id_write = -1,
           azur_id_ioctl = -1, azur_id_qsi = -1, azur_id_qvm = -1, azur_id_setinfo = -1, azur_id_qinfo = -1;

static unsigned int azur_stats_log2( unsigned long long v )
{
    unsigned int b = 0;
    while (v >>= 1) b++;
    return b;
}

static void azur_stats_extra( struct azur_thread_stats *s, unsigned int key, unsigned int a, unsigned int b,
                              unsigned long long ns )
{
    unsigned int i, slot = (key * 31 + a * 7 + b) % AZUR_STATS_EXTRA;

    for (i = 0; i < AZUR_STATS_EXTRA; i++, slot = (slot + 1) % AZUR_STATS_EXTRA)
    {
        struct azur_extra_stat *e = &s->extra[slot];
        if (e->count && (e->key != key || e->a != a || e->b != b)) continue;
        e->key = key; e->a = a; e->b = b;
        e->count++;
        e->ns += ns;
        return;
    }
}

/* for other files: a lock wait (kind 1, a: which lock), a fault handled by Wine (kind 2),
 * the kind of file a read went to (kind 3). Never allocates: safe in a signal handler. */
void azur_stats_note( unsigned int kind, unsigned int a, unsigned long long ns )
{
    struct azur_thread_stats *s = azur_stats;
    if (s) azur_stats_extra( s, AZUR_NOTE + kind, a, azur_stats_log2( ns / 1000 + 1 ), ns );
}

static unsigned long long azur_stats_wall_ms(void)
{
    struct timeval tv;
    gettimeofday( &tv, NULL );
    return (unsigned long long)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

/* the last path component, without anything that could be an argument */
static const char *azur_stats_basename( const char *path, char *buffer, size_t size )
{
    const char *p, *base = path;
    size_t i;

    for (p = path; *p; p++) if (*p == '/' || *p == 92) base = p + 1;
    for (i = 0; base[i] && base[i] != ' ' && base[i] != '{' && i < size - 1; i++) buffer[i] = base[i];
    buffer[i] = 0;
    return buffer;
}

BOOL azur_stats_enabled(void)
{
    if (azur_stats_fd == -2)
    {
        const char *dir = getenv( "WINE_AZUR_STATS" );
        int fd = -1;

        if (dir && dir[0] == '/')
        {
            char path[1024];
            snprintf( path, sizeof(path), "%s/syscalls.%d.log", dir, (int)getpid() );
            fd = open( path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644 );
        }
        if (!__sync_bool_compare_and_swap( &azur_stats_fd, -2, fd ))
        {
            if (fd >= 0) close( fd );
        }
        else if (fd >= 0)
        {
            char line[256];
            int n = snprintf( line, sizeof(line), "M %x virtual_mutex%c",
                          (unsigned int)((ULONG_PTR)azur_stats_virtual_mutex() >> 4) & 0xffff, 10 );
            if (n > 0) write( fd, line, min( n, (int)sizeof(line) - 1 ));
            for (n = 0; n < ARRAY_SIZE(ntsyscall_names); n++)
            {
                const char *name = ntsyscall_names[n];
                if (!strcmp( name, "NtAllocateVirtualMemory" )) azur_id_alloc = n;
                else if (!strcmp( name, "NtFreeVirtualMemory" )) azur_id_free = n;
                else if (!strcmp( name, "NtProtectVirtualMemory" )) azur_id_protect = n;
                else if (!strcmp( name, "NtReadFile" )) azur_id_read = n;
                else if (!strcmp( name, "NtWriteFile" )) azur_id_write = n;
                else if (!strcmp( name, "NtDeviceIoControlFile" )) azur_id_ioctl = n;
                else if (!strcmp( name, "NtQuerySystemInformation" )) azur_id_qsi = n;
                else if (!strcmp( name, "NtQueryVirtualMemory" )) azur_id_qvm = n;
                else if (!strcmp( name, "NtSetInformationFile" )) azur_id_setinfo = n;
                else if (!strcmp( name, "NtQueryInformationFile" )) azur_id_qinfo = n;
            }
        }
    }
    return azur_stats_fd >= 0;
}

/* the program name only (known by the first system call): arguments can hold login tokens */
static void azur_stats_write_name(void)
{
    static int named;
    char line[256], name[64];
    int len;

    if (named || !__sync_bool_compare_and_swap( &named, 0, 1 )) return;
    len = snprintf( line, sizeof(line), "P %llu %d %s%c", azur_stats_wall_ms(), (int)getpid(),
                    main_argc > 0 ? azur_stats_basename( main_argv[0], name, sizeof(name) ) : "?", 10 );
    if (len > 0) write( azur_stats_fd, line, min( len, (int)sizeof(line) - 1 ));
}

static struct azur_thread_stats *azur_stats_get(void)
{
    struct azur_thread_stats *s = azur_stats;

    if (!s)
    {
        struct { MEMORY_SECTION_NAME name; WCHAR buffer[512]; } info;
        void *entry = ntdll_get_thread_data()->start;
        char module[96] = "?", line[256];
        __uint64_t tid = 0;
        SIZE_T len;
        unsigned int i;
        int n;

        azur_stats_write_name();
        if (!(s = calloc( 1, sizeof(*s) ))) return NULL;
        pthread_threadid_np( NULL, &tid );
        s->tid = tid;
        s->last_dump = clock_gettime_nsec_np( CLOCK_UPTIME_RAW );
        azur_stats = s;
        if (entry && !NtQueryVirtualMemory( NtCurrentProcess(), entry, MemoryMappedFilenameInformation,
                                            &info, sizeof(info), &len ))
        {
            const WCHAR *p = info.name.SectionFileName.Buffer, *base = p;
            unsigned int chars = info.name.SectionFileName.Length / sizeof(WCHAR);

            for (i = 0; i < chars; i++) if (p[i] == 92) base = p + i + 1;
            for (i = 0; base + i < p + chars && i < sizeof(module) - 1; i++)
                module[i] = (base[i] > 32 && base[i] < 127) ? (char)base[i] : '_';
            module[i] = 0;
        }
        n = snprintf( line, sizeof(line), "T %llu %llu %04x %p %s%c", azur_stats_wall_ms(), s->tid,
                      (unsigned int)HandleToULong( NtCurrentTeb()->ClientId.UniqueThread ), entry, module, 10 );
        if (n > 0) write( azur_stats_fd, line, min( n, (int)sizeof(line) - 1 ));
    }
    return s;
}

static void azur_stats_dump( struct azur_thread_stats *s, unsigned long long now )
{
    unsigned int t, i, limit;
    int n;

    if (!s->buf && !(s->buf = malloc( AZUR_STATS_BUF ))) return;
    n = snprintf( s->buf, AZUR_STATS_BUF, "S %llu %llu %llu", azur_stats_wall_ms(), s->tid,
                  (now - s->last_dump) / 1000000 );
    for (t = 0; t < 2; t++)
    {
        struct azur_call_stat *stat = t ? s->user : s->nt;
        const char **names = syscall_names[t];

        limit = min( KeServiceDescriptorTable[t].ServiceLimit, t ? AZUR_STATS_USER : AZUR_STATS_NT );
        for (i = 0; i < limit && n < AZUR_STATS_BUF - 96; i++)
        {
            if (!stat[i].count) continue;
            if (names && names[i])
                n += snprintf( s->buf + n, AZUR_STATS_BUF - n, " %s:%u:%llu", names[i], stat[i].count, stat[i].ns / 1000 );
            else
                n += snprintf( s->buf + n, AZUR_STATS_BUF - n, " %x%03x:%u:%llu", t, i, stat[i].count, stat[i].ns / 1000 );
        }
    }
    for (i = 0; i < AZUR_STATS_EXTRA && n < AZUR_STATS_BUF - 96; i++)
    {
        struct azur_extra_stat *e = &s->extra[i];
        static const char * const notes[] = { "note", "lock", "fault", "readfd" };

        if (!e->count) continue;
        if (e->key >= AZUR_NOTE)
            n += snprintf( s->buf + n, AZUR_STATS_BUF - n, " %s@%x^%u:%u:%llu",
                           notes[min( e->key - AZUR_NOTE, 3 )], e->a, e->b, e->count, e->ns / 1000 );
        else
            n += snprintf( s->buf + n, AZUR_STATS_BUF - n, " %s@%x^%u:%u:%llu",
                           ntsyscall_names[e->key], e->a, e->b, e->count, e->ns / 1000 );
    }
    memset( s->extra, 0, sizeof(s->extra) );
    s->buf[n++] = 10;
    memset( s->nt, 0, sizeof(s->nt) );
    memset( s->user, 0, sizeof(s->user) );
    s->last_dump = now;
    write( azur_stats_fd, s->buf, n );
}

static void azur_stats_enter( UINT id, const ULONG_PTR *args )
{
    struct azur_thread_stats *s = azur_stats_get();

    if (!s) return;
    if (s->depth < AZUR_STATS_DEPTH)
    {
        unsigned int d = s->depth;

        s->ids[d] = id;
        s->aux[d] = 0;
        s->aux_a[d] = 0;
        if (!(id >> 12))  /* ntdll calls: the first six arguments are in args */
        {
            int num = id & 0xfff;
            if (num == azur_id_alloc) { s->aux[d] = args[3]; s->aux_a[d] = args[4]; }
            else if (num == azur_id_free || num == azur_id_protect) { s->aux[d] = args[2]; s->aux_a[d] = args[3]; }
            else if (num == azur_id_read || num == azur_id_write) s->aux[d] = args[4];
            else if (num == azur_id_ioctl) s->aux_a[d] = args[5];
            else if (num == azur_id_qsi) s->aux_a[d] = args[0];
            else if (num == azur_id_qvm) s->aux_a[d] = args[2];
            else if (num == azur_id_setinfo || num == azur_id_qinfo) s->aux_a[d] = args[4];
        }
        s->start[d] = clock_gettime_nsec_np( CLOCK_UPTIME_RAW );
    }
    s->depth++;
}

static void azur_stats_leave( UINT id )
{
    struct azur_thread_stats *s = azur_stats;
    UINT idx = (id >> 12) & 3, num = id & 0xfff;
    struct azur_call_stat *stat = NULL;
    unsigned long long now;

    if (!s) return;
    now = clock_gettime_nsec_np( CLOCK_UPTIME_RAW );
    if (idx == 0 && num < AZUR_STATS_NT) stat = &s->nt[num];
    else if (idx == 1 && num < AZUR_STATS_USER) stat = &s->user[num];
    if (stat) stat->count++;
    if (s->depth > AZUR_STATS_DEPTH) s->depth--;  /* nested too deep: counted, not timed */
    else
    {
        /* calls that never return here (NtContinue, NtCallbackReturn) leave entries behind */
        while (s->depth && s->ids[s->depth - 1] != id) s->depth--;
        if (s->depth)
        {
            unsigned int d = --s->depth;
            unsigned long long ns = now - s->start[d];

            if (stat) stat->ns += ns;
            if (!idx)
            {
                int n = num;
                if (n == azur_id_alloc || n == azur_id_free || n == azur_id_protect)
                {
                    const SIZE_T *size = (const SIZE_T *)s->aux[d];
                    azur_stats_extra( s, num, s->aux_a[d], azur_stats_log2( size ? *size : 0 ), ns );
                }
                else if (n == azur_id_read || n == azur_id_write)
                {
                    const IO_STATUS_BLOCK *io = (const IO_STATUS_BLOCK *)s->aux[d];
                    azur_stats_extra( s, num, 0, azur_stats_log2( io ? io->Information : 0 ), ns );
                }
                else if (n == azur_id_ioctl || n == azur_id_qsi || n == azur_id_qvm || n == azur_id_setinfo || n == azur_id_qinfo)
                    azur_stats_extra( s, num, s->aux_a[d], 0, ns );
            }
        }
    }
    if (!s->depth && now - s->last_dump >= 5000000000ull) azur_stats_dump( s, now );
}

void trace_syscall( UINT id, ULONG_PTR *args, ULONG len )
{
    UINT idx = (id >> 12) & 3, num = id & 0xfff;
    const char **names = syscall_names[idx];

    if (azur_stats_fd >= 0)  /* azur syscall-stats */
    {
        azur_stats_enter( id, args );
        if (!TRACE_ON(syscall)) return;
    }
    if (names && names[num])
""")

patch("dlls/ntdll/unix/loader.c", "syscall-stats return",
      """void trace_sysret( UINT id, ULONG_PTR retval )
{
    UINT idx = (id >> 12) & 3, num = id & 0xfff;
    const char **names = syscall_names[idx];

    if (names && names[num])
""",
      """void trace_sysret( UINT id, ULONG_PTR retval )
{
    UINT idx = (id >> 12) & 3, num = id & 0xfff;
    const char **names = syscall_names[idx];

    if (azur_stats_fd >= 0)  /* azur syscall-stats */
    {
        azur_stats_leave( id );
        if (!TRACE_ON(syscall)) return;
    }
    if (names && names[num])
""")

patch("dlls/ntdll/unix/virtual.c", "syscall-stats lock tag",
      """static pthread_mutex_t virtual_mutex;
""",
      """static pthread_mutex_t virtual_mutex;
void *azur_stats_virtual_mutex(void) { return &virtual_mutex; }  /* azur syscall-stats */
""")

patch("dlls/ntdll/unix/virtual.c", "syscall-stats faults",
      """    mutex_lock( &virtual_mutex );  /* no need for signal masking inside signal handler */
    vprot = get_host_page_vprot( page );
""",
      """    if (azur_stats_enabled())  /* azur syscall-stats: faults Wine handles, and how long they wait for the lock */
    {
        unsigned long long t0 = clock_gettime_nsec_np( CLOCK_UPTIME_RAW );
        mutex_lock( &virtual_mutex );
        azur_stats_note( 2, 0, clock_gettime_nsec_np( CLOCK_UPTIME_RAW ) - t0 );
    }
    else
    mutex_lock( &virtual_mutex );  /* no need for signal masking inside signal handler */
    vprot = get_host_page_vprot( page );
""")

patch("dlls/ntdll/unix/server.c", "syscall-stats lock waits",
      """void server_enter_uninterrupted_section( pthread_mutex_t *mutex, sigset_t *sigset )
{
    pthread_sigmask( SIG_BLOCK, &server_block_set, sigset );
    mutex_lock( mutex );
}
""",
      """void server_enter_uninterrupted_section( pthread_mutex_t *mutex, sigset_t *sigset )
{
    pthread_sigmask( SIG_BLOCK, &server_block_set, sigset );
    if (azur_stats_enabled())  /* azur syscall-stats: how long threads wait for the process-wide locks */
    {
        unsigned long long t0 = clock_gettime_nsec_np( CLOCK_UPTIME_RAW );
        mutex_lock( mutex );
        azur_stats_note( 1, (unsigned int)((ULONG_PTR)mutex >> 4) & 0xffff, clock_gettime_nsec_np( CLOCK_UPTIME_RAW ) - t0 );
        return;
    }
    mutex_lock( mutex );
}
""")

patch("dlls/ntdll/unix/file.c", "syscall-stats read kind",
      """    status = server_get_unix_fd( handle, FILE_READ_DATA, &unix_handle, &needs_close, &type, &options );
""",
      """    status = server_get_unix_fd( handle, FILE_READ_DATA, &unix_handle, &needs_close, &type, &options );
    if (!status && azur_stats_enabled()) azur_stats_note( 3, type | (needs_close ? 0x100 : 0), 0 );  /* azur syscall-stats */
""")

# ---------------------------------------------------------------- 14. vprot-range-fast
insert_before("dlls/ntdll/unix/virtual.c", "vprot-range-fast switch",
              """/***********************************************************************
 *           set_page_vprot_bits
""", r"""/* azur-promilia-launcher: vprot-range-fast (see runtime/patches/apply.py 14).
 * Opt-in: WINE_AZUR_VPROT_FAST=1 turns the faster page loops on; unset or 0 keeps Wine's original
 * loops. Read once in virtual_init: the loops also run inside the fault handler, where getenv must
 * not be called. */
static int azur_vprot_fast = -1;

static BOOL azur_vprot_fast_enabled(void)
{
    if (azur_vprot_fast < 0)
    {
        const char *env = getenv( "WINE_AZUR_VPROT_FAST" );
        azur_vprot_fast = env && env[0] == '1';
    }
    return azur_vprot_fast;
}


""", "static BOOL azur_vprot_fast_enabled(void)")

patch("dlls/ntdll/unix/virtual.c", "vprot-range-fast switch init",
      """    pthread_mutex_init( &virtual_mutex, &attr );
    pthread_mutexattr_destroy( &attr );
""",
      """    pthread_mutex_init( &virtual_mutex, &attr );
    pthread_mutexattr_destroy( &attr );
    azur_vprot_fast_enabled();  /* azur vprot-range-fast: read the switch now, not in a signal handler */
""")

patch("dlls/ntdll/unix/virtual.c", "vprot-range-fast bits",
      """#ifdef _WIN64
    for ( ; idx < end; idx++)
    {
        BYTE *ptr = pages_vprot[idx >> pages_vprot_shift] + (idx & pages_vprot_mask);
        *ptr = (*ptr & ~clear) | set;
    }
#else
    for ( ; idx < end; idx++) pages_vprot[idx] = (pages_vprot[idx] & ~clear) | set;
#endif""",
      """#ifdef _WIN64
    if (!azur_vprot_fast_enabled())  /* azur vprot-range-fast switched off: Wine's original loop */
    {
        for ( ; idx < end; idx++)
        {
            BYTE *ptr = pages_vprot[idx >> pages_vprot_shift] + (idx & pages_vprot_mask);
            *ptr = (*ptr & ~clear) | set;
        }
        return;
    }
    while (idx < end)  /* azur vprot-range-fast: one table directory at a time, so the inner loop is a plain byte loop */
    {
        size_t i, n = min( end - idx, pages_vprot_mask + 1 - (idx & pages_vprot_mask) );
        BYTE *ptr = pages_vprot[idx >> pages_vprot_shift] + (idx & pages_vprot_mask);

        for (i = 0; i < n; i++) ptr[i] = (ptr[i] & ~clear) | set;
        idx += n;
    }
#else
    for ( ; idx < end; idx++) pages_vprot[idx] = (pages_vprot[idx] & ~clear) | set;
#endif""")

patch("dlls/ntdll/unix/virtual.c", "vprot-range-fast mprotect",
      """static int mprotect_range( void *base, size_t size, BYTE set, BYTE clear )
{
    size_t i, count;
    char *addr = ROUND_ADDR( base, host_page_mask );
    int prot, next;
    BYTE vprot;

    size = ROUND_SIZE( base, size, host_page_mask );

    vprot = get_host_page_vprot( addr );
    prot = get_unix_prot( (vprot & ~clear) | set );
    for (count = i = 1; i < size / host_page_size; i++, count++)
    {
        vprot = get_host_page_vprot( addr + count * host_page_size );
        next = get_unix_prot( (vprot & ~clear) | set );
        if (next == prot) continue;
        if (mprotect_exec( addr, count * host_page_size, prot )) return -1;
        addr += count * host_page_size;
        prot = next;
        count = 0;
    }
    return mprotect_exec( addr, count * host_page_size, prot );
}""",
      """/* azur-promilia-launcher: vprot-range-fast (see runtime/patches/apply.py)
 * How many host pages from addr on (at least 1, at most max) have the same vprot byte as the first. */
static size_t azur_vprot_run( const char *addr, size_t max )
{
#ifdef _WIN64
    size_t idx = (size_t)addr >> page_shift, i = 1, n;
    const BYTE *ptr;
    UINT64 pattern;

    if (host_page_size != page_size) return 1;
    if ((idx >> pages_vprot_shift) >= pages_vprot_size || !pages_vprot[idx >> pages_vprot_shift]) return 1;
    ptr = pages_vprot[idx >> pages_vprot_shift] + (idx & pages_vprot_mask);
    n = min( max, pages_vprot_mask + 1 - (idx & pages_vprot_mask) );  /* stay inside this table directory */
    pattern = ptr[0] * 0x0101010101010101ull;
    while (i + 8 <= n)
    {
        UINT64 chunk;
        memcpy( &chunk, ptr + i, sizeof(chunk) );
        if (chunk != pattern) break;
        i += 8;
    }
    while (i < n && ptr[i] == ptr[0]) i++;
    return i;
#else
    return 1;
#endif
}

static int mprotect_range( void *base, size_t size, BYTE set, BYTE clear )
{
    size_t i, count, pages;  /* count: pages in the current run, pages: pages left from the start of that run */
    char *addr = ROUND_ADDR( base, host_page_mask );
    int prot, next;
    BYTE vprot;

    size = ROUND_SIZE( base, size, host_page_mask );

    vprot = get_host_page_vprot( addr );
    prot = get_unix_prot( (vprot & ~clear) | set );
    if (!azur_vprot_fast_enabled())  /* azur vprot-range-fast switched off: Wine's original loop */
    {
        for (count = i = 1; i < size / host_page_size; i++, count++)
        {
            vprot = get_host_page_vprot( addr + count * host_page_size );
            next = get_unix_prot( (vprot & ~clear) | set );
            if (next == prot) continue;
            if (mprotect_exec( addr, count * host_page_size, prot )) return -1;
            addr += count * host_page_size;
            prot = next;
            count = 0;
        }
        return mprotect_exec( addr, count * host_page_size, prot );
    }
    pages = size / host_page_size;
    count = 1;
    while (count < pages)
    {
        /* pages with the same vprot byte as the one before get the same protection: skip them together */
        count += azur_vprot_run( addr + (count - 1) * host_page_size, pages - count + 1 ) - 1;
        if (count >= pages) break;
        vprot = get_host_page_vprot( addr + count * host_page_size );
        next = get_unix_prot( (vprot & ~clear) | set );
        if (next == prot)
        {
            count++;
            continue;
        }
        if (mprotect_exec( addr, count * host_page_size, prot )) return -1;
        addr += count * host_page_size;
        pages -= count;
        prot = next;
        count = 1;
    }
    return mprotect_exec( addr, count * host_page_size, prot );
}""")

# ---------------------------------------------------------------- 15. qpc-user
insert_before("dlls/ntdll/unix/loader.c", "qpc-user clock check",
              "/* azur-promilia-launcher: engine-defaults (see runtime/patches/apply.py) */",
              r'''/* azur qpc-user: see runtime/patches/apply.py (15) */
#if defined(__APPLE__) && defined(__x86_64__)
#include <mach/mach_time.h>
#endif
static void azur_qpc_check_clock(void)
{
#if defined(__APPLE__) && defined(__x86_64__)
    const char *v = getenv( "WINE_AZUR_QPC_USER" );
    mach_timebase_info_data_t tb;
    unsigned long long cont, t;
    unsigned int lo, hi, i;
    int translated = 0;
    size_t size = sizeof(translated);

    if (!v || strcmp( v, "1" )) return;
    /* ntdll's QueryPerformanceCounter may use rdtsc only if rdtsc counts the nanoseconds of
     * mach_continuous_time, which is what the system call returns. Rosetta does that. */
    if (!sysctlbyname( "sysctl.proc_translated", &translated, &size, NULL, 0 ) && translated &&
        !mach_timebase_info( &tb ) && tb.numer == 1 && tb.denom == 1)
    {
        for (i = 0; i < 3; i++)
        {
            cont = mach_continuous_time();
            __asm__ __volatile__( "rdtsc" : "=a" (lo), "=d" (hi) );
            t = ((unsigned long long)hi << 32) | lo;
            if (t >= cont && t - cont < 100000) return;  /* the same clock, read 0.1 ms apart at most */
        }
    }
    setenv( "WINE_AZUR_QPC_USER", "0", 1 );
#endif
}

''', "azur qpc-user: see runtime/patches/apply.py (15)")
patch("dlls/ntdll/unix/loader.c", "qpc-user clock check call",
      """    init_paths();
    azur_load_engine_defaults();
""",
      """    init_paths();
    azur_load_engine_defaults();
    azur_qpc_check_clock();
""")
patch("dlls/ntdll/time.c", "qpc-user",
      """/******************************************************************************
 *  RtlQueryPerformanceCounter   [NTDLL.@]
 */
BOOL WINAPI DECLSPEC_HOTPATCH RtlQueryPerformanceCounter( LARGE_INTEGER *counter )
{
    NtQueryPerformanceCounter( counter, NULL );
    return TRUE;
}
""",
      """#ifdef __x86_64__
/* azur qpc-user: see runtime/patches/apply.py (15) */
static volatile LONG azur_qpc_state;      /* 0: not decided, 1: rdtsc, -1: system call, 2: being decided */
static volatile LONGLONG azur_qpc_bias;   /* added to rdtsc / 100: 0 while rdtsc counts like the system call */
static volatile LONGLONG azur_qpc_due;    /* rdtsc value at which to compare with the system call again */

static inline ULONGLONG azur_rdtsc(void)
{
    ULONG lo, hi;
    __asm__ __volatile__( "rdtsc" : "=a" (lo), "=d" (hi) );
    return ((ULONGLONG)hi << 32) | lo;
}

static BOOL azur_qpc_decide(void)
{
    static const WCHAR name[] = {'W','I','N','E','_','A','Z','U','R','_','Q','P','C','_','U','S','E','R'};
    RTL_USER_PROCESS_PARAMETERS *params = NtCurrentTeb()->Peb->ProcessParameters;
    WCHAR value[4];
    SIZE_T len = 0;
    LONG state = -1;

    if (InterlockedCompareExchange( &azur_qpc_state, 2, 0 )) return FALSE;  /* another thread decides */
    if (!params || !params->Environment)
    {
        InterlockedExchange( &azur_qpc_state, 0 );  /* too early: decide on a later call */
        return FALSE;
    }
    /* the Unix side (loader.c) has set it to 0 unless rdtsc counts like mach_continuous_time */
    if (!RtlQueryEnvironmentVariable( NULL, name, ARRAY_SIZE(name), value, ARRAY_SIZE(value), &len ) &&
        len == 1 && value[0] == '1')
    {
        azur_qpc_due = azur_rdtsc() + 1000000000;
        state = 1;
    }
    InterlockedExchange( &azur_qpc_state, state );
    return state == 1;
}

/* Once a second one caller compares with the system call. If that is more than 1 ms ahead (an
 * rdtsc that did not count a sleep), the difference is added, so the counter never goes back. */
static void azur_qpc_recheck( ULONGLONG now, LONGLONG due )
{
    LARGE_INTEGER sys;
    LONGLONG ahead;

    if (InterlockedCompareExchange64( &azur_qpc_due, now + 1000000000, due ) != due) return;
    NtQueryPerformanceCounter( &sys, NULL );
    ahead = sys.QuadPart - ((LONGLONG)(azur_rdtsc() / 100) + azur_qpc_bias);
    if (ahead > 10000) azur_qpc_bias += ahead;
}
#endif

/******************************************************************************
 *  RtlQueryPerformanceCounter   [NTDLL.@]
 */
BOOL WINAPI DECLSPEC_HOTPATCH RtlQueryPerformanceCounter( LARGE_INTEGER *counter )
{
#ifdef __x86_64__
    if (azur_qpc_state == 1 || (!azur_qpc_state && azur_qpc_decide()))
    {
        ULONGLONG now = azur_rdtsc();
        LONGLONG due = azur_qpc_due;

        if ((LONGLONG)(now - due) >= 0) azur_qpc_recheck( now, due );
        counter->QuadPart = (LONGLONG)(now / 100) + azur_qpc_bias;
        return TRUE;
    }
#endif
    NtQueryPerformanceCounter( counter, NULL );
    return TRUE;
}
""")

# ---------------------------------------------------------------- 16. cef-args
insert_before("dlls/ntdll/loader.c", "cef-args",
              "/*************************************************************************\n *\t\tbuild_module\n",
              r'''#ifdef __i386__
/* azur cef-args: see runtime/patches/apply.py (16)
 * Nexon Plug 4.1.0.77 sets cef_settings_t.command_line_args_disabled, so Chromium drops the switches
 * the launcher passes (--in-process-gpu, software GL) and the window stays black. In its browser
 * process libcef.dll copies 0 for that field instead: the same 12 bytes and the same change as
 * CW HACK 19252 (in apply_binary_patches) for another 32-bit CEF build. */
static BOOL azur_cef_args_has( const UNICODE_STRING *str, const WCHAR *what, SIZE_T len )
{
    SIZE_T i, n = str->Buffer ? str->Length / sizeof(WCHAR) : 0;

    for (i = 0; i + len <= n; i++) if (!wcsnicmp( str->Buffer + i, what, len )) return TRUE;
    return FALSE;
}

static void azur_cef_args( WINE_MODREF *wm )
{
    /* CefSettingsTraits::set: mov eax,[edi+0x3c]; mov [esi+0x3c],eax  ->  xor eax,eax; nop; ... */
    static const BYTE before[] = { 0x8b, 0x47, 0x38, 0x89, 0x46, 0x38, 0x8b, 0x47, 0x3c, 0x89, 0x46, 0x3c };
    static const BYTE after[]  = { 0x8b, 0x47, 0x38, 0x89, 0x46, 0x38, 0x31, 0xc0, 0x90, 0x89, 0x46, 0x3c };
    static const ULONG_PTR offsets[] =
    {
        0x112993,   /* CEF 109 of Nexon Plug 4.1.0.76 and 4.1.0.77 (libcef.dll of 167,478,784 bytes) */
    };
    static const WCHAR name[] = {'W','I','N','E','_','A','Z','U','R','_','C','E','F','_','A','R','G','S'};
    static const WCHAR exe[] = {'\\','N','e','x','o','n','P','l','u','g','.','e','x','e'};
    static const WCHAR type[] = {' ','-','-','t','y','p','e','='};
    RTL_USER_PROCESS_PARAMETERS *params = NtCurrentTeb()->Peb->ProcessParameters;
    const UNICODE_STRING *image = params ? &params->ImagePathName : NULL;
    WCHAR value[4];
    SIZE_T len = 0;
    unsigned int i;

    if (!image || !image->Buffer || image->Length < sizeof(exe) ||
        wcsnicmp( image->Buffer + (image->Length - sizeof(exe)) / sizeof(WCHAR), exe, ARRAY_SIZE(exe) ))
        return;
    if (azur_cef_args_has( &params->CommandLine, type, ARRAY_SIZE(type) )) return;  /* a Chromium child process */
    if (!RtlQueryEnvironmentVariable( NULL, name, ARRAY_SIZE(name), value, ARRAY_SIZE(value), &len ) &&
        len == 1 && value[0] == '0')
        return;

    for (i = 0; i < ARRAY_SIZE(offsets); i++)
    {
        BYTE *target = (BYTE *)wm->ldr.DllBase + offsets[i];
        void *addr = target;
        SIZE_T size = sizeof(after);
        ULONG old;

        if (wm->ldr.SizeOfImage < offsets[i] + sizeof(before) || memcmp( target, before, sizeof(before) ))
            continue;
        if (NtProtectVirtualMemory( NtCurrentProcess(), &addr, &size, PAGE_EXECUTE_READWRITE, &old ))
        {
            MESSAGE( "azur cef-args: could not change libcef.dll, so Nexon Plug may ignore its command line switches\n" );
            return;
        }
        memcpy( target, after, sizeof(after) );
        NtProtectVirtualMemory( NtCurrentProcess(), &addr, &size, old, &old );
        MESSAGE( "azur cef-args: Nexon Plug reads its command line switches again (libcef.dll +%#lx)\n",
                 (unsigned long)offsets[i] );
        return;
    }
    MESSAGE( "azur cef-args: libcef.dll is not a CEF build this runtime knows, so Nexon Plug may ignore its command line switches\n" );
}
#endif

''', "azur cef-args: see runtime/patches/apply.py (16)")
patch("dlls/ntdll/loader.c", "cef-args call",
      """        apply_binary_patches( wm );
    }
#endif
""",
      """        apply_binary_patches( wm );
    }
#endif

#ifdef __i386__
    /* azur cef-args (apply.py 16) */
    if (!wcscmp( wm->ldr.BaseDllName.Buffer, L"libcef.dll" )) azur_cef_args( wm );
#endif
""")

print("all patches applied")
