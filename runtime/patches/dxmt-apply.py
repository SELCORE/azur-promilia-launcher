"""Fixes applied to DXMT v0.80 before building it (runtime/build-runtime.sh dxmt).

usage: python3 -I runtime/patches/dxmt-apply.py <dxmt source dir>

DXMT v0.80 can hang the GPU for tens of seconds while drawing with geometry or tessellation
shaders, long enough for macOS to freeze the whole screen (WindowServer watchdog). Seen with
Azur Promilia on an M5 Pro; reported upstream for an M5 MacBook Air in 3Shain/dxmt#200.

1. gs/ts-marshal-loop (src/dxmt/dxmt_command.metal) - upstream aadf0fb
   gs_/ts_draw_arguments_marshal never advance `index`, so a batch of more than one task loops
   forever on the GPU.
2. gs/ts-marshal-guard (src/dxmt/dxmt_command.metal) - upstream 46911d7 + 3Shain/dxmt#200
   An empty draw underflows `(count - 1)` to 0xFFFFFFFF and the 32-bit `x * instances` wraps
   past the size check, so the GPU gets a gigantic dispatch. Treat empty draws as nothing to
   dispatch, avoid dividing by zero, and compare in 64 bits.
3. skip-empty-draws (src/d3d11/d3d11_context_impl.cpp) - upstream 46911d7
   Draw/DrawIndexed/DrawInstanced/DrawIndexedInstanced with no vertices or instances return
   before reaching the GPU.

4. build fixes for Xcode 27's Metal compiler and GCC 16 (same as upstream main).

5. auto-hdr (src/dxmt/dxmt_presenter.{hpp,cpp}, src/dxmt/dxmt_command.metal,
   src/dxmt/dxmt_hud_state.{hpp,cpp}, src/d3d11/d3d11_swapchain.cpp)
   Azur Promilia has no HDR option on PC, so on an HDR (EDR) Mac display it is shown as plain SDR.
   With DXMT_AUTO_HDR=1, an SDR swapchain is presented on a half-float EDR layer (extended linear
   sRGB). Colours are widened past sRGB (x DXMT_AUTO_HDR_SATURATION chroma, default 1.15, which
   reaches into the display's P3 gamut), mid-tones keep SDR white (x DXMT_AUTO_HDR_PAPER, default 1)
   and highlights rise smoothly up to DXMT_AUTO_HDR_PEAK x SDR white (default 4), capped at the EDR
   headroom macOS gives the screen at that moment. On a bright screen the headroom is small (x1.2
   at high brightness on a MacBook Pro), so SDR white is lowered down to DXMT_AUTO_HDR_PAPER_MIN
   (default 0.75) to keep up to 2.5x between white and highlights. The Metal HUD shows one line
   "Auto HDR: room xN white W peak xP". HDR swapchains (PQ, scRGB) are not touched.

6. min-frame-latency (src/d3d11/d3d11_device.cpp, src/d3d11/d3d11_swapchain.cpp)
   After every Present, DXMT waits for frame N - latency to finish on the GPU. A game that sets its
   frame latency to 1 (to cut input lag) makes CPU and GPU take turns, so both sit half idle and the
   frame rate halves. DXMT_MIN_FRAME_LATENCY=N keeps the latency at N or more. The Metal HUD line
   also shows the latency in use and how long Present and nextDrawable waited on average.

7. display-desc-cache (src/winemetal/unix/winemetal_unix.c)
   Older samples showed Unity asking DXGI for the output (and its HDR description) every frame,
   and each new DXGI output object asks macOS for the display's colour profile: an XPC round trip
   to the ColorSync service plus parsing the profile, 2-5% of the game's main thread in those
   samples. Nothing released the profile, its four tags or the NSScreen objects either, so memory
   grew a little with every output.
   The primaries and white point of a display are kept for DXMT_DISPLAY_DESC_CACHE_MS milliseconds
   when that is set (unset or 0: no cache; opt-in since p11 because the one in-game comparison
   showed no gain, the low-spec engine sets 2000); the EDR headroom is still read on every call
   because it follows the screen brightness. The ColorSync and AppKit objects are always released.
   Measured for p13 (M5 Pro): a new output takes about 0.9 ms without the cache and 0.2 ms with
   it, and each uncached one sends colorsyncd exactly three messages (four more when a process
   first connects), which `top -l 1 -c e -pid <colorsyncd> -stats pid,msgrecv` counts without
   touching the game. In about 10 minutes of play with the cache off (two runs of the game, one
   from its start) colorsyncd got at most 83 messages that were not from tests: at most ~26
   outputs, 0.04 a second, not one a frame. The cache saves under 20 ms in those 10 minutes, so
   the test engine no longer sets it (p13). Where the 2-5% came from is not known. An empty DXGI
   log fits this: 8 writes a line only every 256 outputs.

8. dxgi-output-count (src/dxgi/dxgi_output.cpp)
   With DXMT_PACING_LOG=1 the DXGI log (<exe>_dxgi.log) gets a line for every 256 DXGI outputs the
   game creates, with the rate, so the cost in 7 can be judged from a real run. Nothing otherwise.

9. log-flush (src/util/log/log.cpp)
   DXMT writes its log files (<exe>_d3d11.log, <exe>_dxgi.log) through a buffered stream, so the
   last few KB never reached the disk when the game crashed or was killed, and short runs left
   <exe>_dxgi.log empty (the lines from 8 were lost every time, 2026-12-03). Error-level lines, which
   are DXMT's real errors and the azur lines of 6 and 8 (about one a second with DXMT_PACING_LOG=1),
   are now flushed as they are written, so they are on disk when the game crashes. Lower levels are
   still buffered, because some games log warnings every frame (p13). No switch: it only changes when
   lines reach the disk, not what the game sees. Azur Promilia writes no error-level lines of its own
   (the launcher's 2026-12-05 log: 448 lines in 7.5 minutes, all azur pacing lines), so this is about
   one flush a second with DXMT_PACING_LOG=1 and none without it.

10. staging-cap (src/dxmt/dxmt_resource_initializer.{hpp,cpp}, src/dxmt/dxmt_ring_bump_allocator.hpp)
   Texture data given at creation (CreateTexture2D with initial data, what Unity loads) is copied into
   32 MB staging blocks and sent to the GPU only at the next command chunk (Flush/Present). A loading
   burst therefore grows the ring to the size of the burst, blocks of the previous load are not reused
   by the next one, and the ring shrinks by one block per ~300 frames afterwards. With
   DXMT_STAGING_CAP_MB=N the pending uploads are sent every N MB, and right before another block would
   be taken the GPU's progress is read again so a finished block is reused. Measured with a test exe
   (runtime p12, DXMT 0.80, M5 Pro, all textures created in one frame, Metal currentAllocatedSize at the
   peak / upload memory still held after the textures were released / time to create them):
     BC7 2048x2048 x64 (341 MB)       off 695 / 353 MB, 68-84 ms    16: 439 / 97 MB, 33-36 ms
     RGBA 2048x2048 x32 (683 MB)      off 1714 / 1025 MB, 143 ms    16: 786 / 97 MB, 54 ms
     the BC7 load three times         off 1079 / 737 MB             16: 439 / 97 MB
     BC7 256x256 x2048 (179 MB)       off 386 / 194 MB, 90 ms       16: 290 / 98 MB, 72 ms
     a frame after every 4 BC7 2048   off 439 / 97 MB               32: the same (the cap never fires)
   32 gave 471-503 / 129-161 MB for the first line, 64 gave 567 / 225, 128 gave 631 / 289.
   Upstream also drops an upload when more than ~9,300 texture levels are created between two chunks
   (the 1 MB command heap fills, flushInternal() and `continue` leave the do/while(0)): read back, 1,100
   BC7 256x256 textures had 1 wrong row and 3,000 had 5. The cap sends the batch before the heap fills
   unless the levels average under ~1.7 KB, so those runs read back clean with 16; the drop itself is
   not fixed here (12 does that). Opt-in: unset or 0 is upstream behaviour; the low-spec engine sets 16.

11. hidden-fps (src/winemetal/unix/winemetal_unix.c, src/d3d11/d3d11_swapchain.cpp)
   macOS does not slow a game whose window cannot be seen, and DXMT's frame cap is not kept for such a
   window either: presentDrawable:afterMinimumDuration: is ignored and two drawables are handed out per
   refresh. A minimized window with a blit-model swap chain presents nothing at all (Present returns
   DXGI_STATUS_OCCLUDED at once), so nothing paces the game. Measured with a test exe (3 ms of work a
   frame, 320x180, frame cap 60 on a 60 Hz screen, runtime p13, DXMT 0.80, M5 Pro, macOS 27; frames a
   second / CPU of the process in % of a core, in 10 s periods over 80 s out of sight):
     visible                                    60.2 / 26
     minimized                                  119.8-120.1 / 45-46
     covered by a window of another app         118.9-120.1 / 43-47
     minimized, blit model                      330.7-331.7 / 105
   With DXMT_HIDDEN_FPS=N a window of which NSWindow.occlusionState says that no part can be seen is
   paced where its frames take their drawable (winemetal.so), and the skipped presents of the minimized
   blit model in d3d11.dll: not at all for the first second (a Space switch, Mission Control), to 2N a
   second for the rest of the first minute, to N after that, and not at all again as soon as it can be
   seen (the visibility is asked on the main thread 20 times a second while frames are paced, twice a
   second otherwise). The same test with N=15, first minute / after it:
     minimized                                  30.0 / 14-15     15.0 / 8
     covered by a window of another app         30.0 / 14-15     15.0 / 8
     minimized, blit model                      29.9-30.1 / 11   15.0 / 6
   A window that is not on the screen at all was paced the same way (seen in these runs while the Mac's
   user was in another app, probably full screen on another Space). A window that can be seen is not
   touched: 59.8-60.0 / 29-31 with and without the switch (640x360, two rounds each).
   The first minute is slowed less because Unity spreads loading over frames, so a load the player waits
   out behind another window takes longer at a low rate. Upper bound from two recorded starts of the real
   game (Metal HUD frame times, M5 Pro, 2026-12-05; every frame stretched to the paced frame time): the
   26 s and 18 s loads into the field would take x1.24 at 30 a second (6.4 s and 4.3 s more) and x1.67 /
   x1.63 at 15 (17.4 s and 11.3 s more); the 8 s and 12 s loads after login x1.52 / x1.48 at 30 and
   x2.74 / x2.54 at 15.
   The waits must not be ordinary ones: macOS delays the timed waits of an app none of whose windows can
   be seen, from about half a minute on (measured: a 63 ms nanosleep, select, mach_wait_until or
   pthread_cond_timedwait 37-61 ms late on average and 75 ms at worst, Wine's Sleep() likewise). The
   first build of this patch slept that way and a minimized window fell to 5.6-6.2 frames a second
   instead of 15. Now winemetal.so waits on a kevent timer marked critical (0.2 ms late at most on
   average) and d3d11.dll on a waitable timer, which wineserver counts (0.6-1.0 ms late); with them both
   paths held 15.0 (frames 66-68 ms apart) to the end of the 80 s.
   DXMT_HIDDEN_BEAT=<unix path>: that file is touched once a second while frames are paced. A watcher
   that judges the game by its CPU use needs it, because a paced game can sit below its threshold (the
   launcher's hang watcher counts a game under 15% of a core as stuck once its log is quiet too).
   Each change is written with NSLog ("azur hidden-fps: window not visible, 30 frames a second",
   "... visible again"), which puts the line on stderr with the same time and process prefix as the Metal
   HUD's frame lines, so a frame record can leave the paced spans out; the d3d11.dll path writes
   "azur hidden-fps: window minimized, N frames a second" to <exe>_d3d11.log.
   Opt-in: unset or 0 is upstream behaviour and none of the code runs; the low-spec engine sets 15, and
   the launcher sets 0 for the next start after a hang with it on (p14).
   Not checked: the real game (which swap chain it uses, what it does of its own when unseen, whether a
   load behind another window stays within the bound above), a hidden app (Cmd-H), a locked or sleeping
   screen, a recording or stream of the unseen window (it would get the paced frames).

12. init-guard (src/dxmt/dxmt_resource_initializer.{hpp,cpp}, src/dxmt/dxmt_ring_bump_allocator.hpp)
   The first contents of a texture or buffer (the data given at creation, or zeros) are queued by loops of
   the form do { RETAIN; ALLOC_...; fill in the command } while (0). When an allocation in such a loop
   fails, its macro sends what is pending to the GPU and leaves with `continue`, which ends a do/while(0):
   the initialization at hand is never queued, and nothing is logged. Three ways there:
     a. the 1 MB command heap is full: over ~9,300 texture levels between two command chunks (see 10);
     b. the zero buffer has to grow: a texture created without data that is larger than any before it is
        not zero-filled (allocateZeroBuffer sends the batch, forgets its buffer and returns nothing);
     c. Metal gives no buffer (newBuffer returns nil) for a 32 MB staging block or for the zero buffer.
   In c more goes wrong, by the code: the copy command of that upload is already linked into the batch and
   is encoded as the heap left it (the command of an earlier batch at that offset). The block without a
   buffer stays in the staging ring, so every upload that lands in it is dropped until it counts as full,
   and again each time the ring comes round to it, to the end of the process. A refused zero buffer is
   remembered as present, so no texture up to that size is zero-filled any more, and a fill of no buffer
   is encoded each time.
   With DXMT_INIT_GUARD=1 the pass is made again after the forced flush, twice at most. A command that was
   linked but not filled in is encoded as a no-op. A block that came without a buffer leaves the ring's
   rotation at once (it is freed like an ad-hoc block), and before the pass is made again the uploads sent
   so far are waited for, 2 s at most and not a second time for a batch that did not finish, so that a
   block whose uploads are done is reused when Metal still gives none. A refused zero buffer is asked for
   again. The upload command buffers are kept until they finish, and one that failed is named in the log;
   upstream never looks at them (only render command buffers get "Device error at frame"). The queue has
   two of them, and one that is kept may still count as taken, so at most one that has not finished is
   kept when the next is asked for; with two, the older one is waited for, where upstream waits as well
   (inside commandBuffer()).
   Lines in <exe>_d3d11.log, error level, the 1st, 2nd, 4th, 8th ... of each kind:
     azur init-guard: initialization repeated after a forced flush (<why>, N so far)
     azur init-guard: initialization dropped after two more passes (<why>, N so far)
     azur init-guard: upload <batch> failed (N so far): <Metal's error>
     azur init-guard: upload <batch> not finished after 2 s        (every time)
   <why> is "command heap full", "zero buffer grew to N KB", "no upload block of N KB" or "no zero buffer
   of N KB".
   Measured with test exes (runtime p13r2, DXMT 0.80, M5 Pro, macOS 27; textures created with their data
   in one frame and read back; rows that differ from what was uploaded, switch off -> on):
     a. BC7 256x256 with mips x1,100 / x2,048 / x3,000 (141,900 / 264,192 / 387,000 rows)
          1 / 1 / 5 -> 0 / 0 / 0, with one or two "command heap full" passes. With DXMT_STAGING_CAP_MB=16
          the heap never fills (0 rows, no line).
     c. BC7 2048x2048 x64, three times over (65,600 rows a time), staging blocks refused by a test hook:
          the 3rd                       6,270 /  5,638 /  5,894 -> 0 / 0 / 0
          the 2nd, cap 16              23,864 / 23,448 / 22,552 -> 0 / 0 / 0
          the 3rd and all after it     29,299 / 30,025 / 30,687 -> 0 / 0 / 0   (two blocks taking turns)
          the 2nd and all after, cap 16
                                       36,003 / 46,958 / 41,576 -> 0 / 0 / 0   (one block)
          the same two with the wait cut to nothing by the hook: 992 / 976 / 992 and 272 / 912 / 784
          (16 / 2,560 / 288 in another run), each with "not finished" and "dropped" lines
          every block (x16 1024x1024, 8,208 rows): all rows wrong either way, on with "dropped" lines
     b. 64 RGBA textures without data, each larger than the one before: all read back as zero with and
        without the switch (macOS hands out zeroed texture memory in this test), so only the log shows
        it: one "zero buffer grew" pass for every texture after the first. A zero buffer refused by the
        hook was asked for again and given; upstream went on without a crash.
   Cost: none that could be measured. BC7 256x256 x3,000, 14 runs each way in three sets (off-on,
   on-off-off-on and off-on-on-off in turn): created in 269-349 ms (median 310) off and 282-386 ms
   (median 304.5) on; a run and the one after it differ by -36 to +113 ms (on minus off, median +7).
   BC7 2048x2048 x64 with cap 16, four runs each: 83-118 ms (median 100) off and 84-117 ms (median 93.5)
   on. Metal memory the same in both (282.9 MB at the peak and 1.6-1.7 MB after release; 439.4 and
   97.4 MB with the cap). With the switch on the zero buffer stays as large as the largest texture level
   created without data (upstream ends up with the size of the texture after the one it skipped).
   Opt-in: unset or 0 is upstream behaviour (the added code only notes why a pass ended); the low-spec
   engine sets 1, and the launcher sets 0 for the next start after a hang with it on (p15).
   Not checked: the real game (its log will say whether it ever gets here), whether Metal ever refuses a
   buffer on a Mac that is short of memory, an upload that really fails on the GPU (the "failed" line
   was only made by the hook, with no error text), a wait that really runs out.

Running it again on a patched tree is fine.
"""
import os
import sys

src = sys.argv[1]


def patch(rel, name, old, new, count=1):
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


metal = "src/dxmt/dxmt_command.metal"

# 1. advance to the next task (both marshal kernels end their loop the same way)
patch(metal, "gs/ts-marshal-loop",
      "    if (task.end_of_command)\n      break;\n  };\n",
      "    if (task.end_of_command)\n      break;\n    index++;  /* azur: upstream aadf0fb */\n  };\n",
      2)

# 2. TS: no division by zero, no underflow, 64-bit size check
patch(metal, "ts-marshal-guard",
      "    uint patch_count_per_instance = task.draw_arguments.x / (uint)task.control_point_count;\n"
      "    uint x = (patch_count_per_instance - 1) / task.patch_per_group + 1;\n"
      "    if (x * task.draw_arguments.y > task.max_object_threadgroups) {\n",
      "    /* azur: upstream 46911d7 + 3Shain/dxmt#200 */\n"
      "    uint patch_count_per_instance = task.control_point_count\n"
      "        ? task.draw_arguments.x / (uint)task.control_point_count : 0;\n"
      "    uint x = (patch_count_per_instance && task.patch_per_group)\n"
      "        ? (patch_count_per_instance - 1) / task.patch_per_group + 1 : 0;\n"
      "    if (!x || !task.draw_arguments.y ||\n"
      "        (ulong)x * (ulong)task.draw_arguments.y > task.max_object_threadgroups) {\n")

# 2. GS: same for the geometry shader marshal
patch(metal, "gs-marshal-guard",
      "    uint x = (task.draw_arguments.x - 1) / task.vertex_count_per_warp + 1;\n"
      "    if (x * task.draw_arguments.y > task.max_object_threadgroups) {\n",
      "    /* azur: upstream 46911d7 + 3Shain/dxmt#200 */\n"
      "    uint x = (task.draw_arguments.x && task.vertex_count_per_warp)\n"
      "        ? (task.draw_arguments.x - 1) / task.vertex_count_per_warp + 1 : 0;\n"
      "    if (!x || !task.draw_arguments.y ||\n"
      "        (ulong)x * (ulong)task.draw_arguments.y > task.max_object_threadgroups) {\n")

# 3. empty draws never reach the GPU
ctx = "src/d3d11/d3d11_context_impl.cpp"
patch(ctx, "skip-empty-draw",
      "  Draw(UINT VertexCount, UINT StartVertexLocation) override {\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n",
      "  Draw(UINT VertexCount, UINT StartVertexLocation) override {\n"
      "    if (unlikely(!VertexCount))  /* azur: upstream 46911d7 */\n"
      "      return;\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n")
patch(ctx, "skip-empty-draw-indexed",
      "  DrawIndexed(UINT IndexCount, UINT StartIndexLocation, INT BaseVertexLocation) override {\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n",
      "  DrawIndexed(UINT IndexCount, UINT StartIndexLocation, INT BaseVertexLocation) override {\n"
      "    if (unlikely(!IndexCount))  /* azur: upstream 46911d7 */\n"
      "      return;\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n")
patch(ctx, "skip-empty-draw-instanced",
      "      override {\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n\n"
      "    WMTPrimitiveType Primitive;\n",
      "      override {\n"
      "    if (unlikely(!VertexCountPerInstance || !InstanceCount))  /* azur: upstream 46911d7 */\n"
      "      return;\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n\n"
      "    WMTPrimitiveType Primitive;\n")
patch(ctx, "skip-empty-draw-indexed-instanced",
      "      UINT StartInstanceLocation\n"
      "  ) override {\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n",
      "      UINT StartInstanceLocation\n"
      "  ) override {\n"
      "    if (unlikely(!IndexCountPerInstance || !InstanceCount))  /* azur: upstream 46911d7 */\n"
      "      return;\n"
      "    std::lock_guard<mutex_t> lock(mutex);\n")

# 4. build fixes for newer toolchains (both as in upstream main)
#    - Xcode 27's Metal compiler changed the internal atomic builtin; use the public API
patch("src/airconv/shaders/air_tessellation.metal", "metal-atomic-api",
      "  return __metal_atomic_fetch_add_explicit(out_count, 1, int(memory_order_relaxed), __METAL_MEMORY_SCOPE_THREADGROUP__);\n",
      "  return atomic_fetch_add_explicit(reinterpret_cast<threadgroup atomic_int *>(out_count), 1, memory_order_relaxed);\n")
#    - GCC 16 no longer pulls in <iomanip> indirectly
patch("src/util/com/com_guid.cpp", "include-iomanip",
      "#include <mutex>\n#include <unordered_set>\n",
      "#include <iomanip>\n#include <mutex>\n#include <unordered_set>\n")

# 5. auto-hdr: SDR games on an EDR (HDR) Mac display
#    Games that only draw SDR (Azur Promilia has no HDR option on PC) get an EDR layer instead of
#    an 8-bit sRGB one when DXMT_AUTO_HDR=1: the image is linearised, mid-tones keep their SDR
#    brightness (times DXMT_AUTO_HDR_PAPER, default 1) and highlights are lifted smoothly up to
#    DXMT_AUTO_HDR_PEAK times SDR white (default 4), never past the headroom macOS gives right now.
#    Swapchains that are already HDR (PQ or scRGB) are left alone.
pres_h = "src/dxmt/dxmt_presenter.hpp"
pres = "src/dxmt/dxmt_presenter.cpp"

patch(pres_h, "auto-hdr metadata",
      "struct DXMTPresentMetadata {\n  float edr_scale;\n  float max_content_luminance;\n  float max_display_luminance;\n};",
      "struct DXMTPresentMetadata {\n  float edr_scale;\n  float max_content_luminance;\n  float max_display_luminance;\n"
      "  float auto_hdr_peak;   /* azur auto-hdr */\n  float auto_hdr_paper;\n  float auto_hdr_saturation;\n};")
patch(pres_h, "auto-hdr members",
      "  void buildRenderPipelineState(bool is_pq, bool with_hdr_metadata, bool is_ms, bool gamma_enable);\n",
      "  void buildRenderPipelineState(bool is_pq, bool with_hdr_metadata, bool is_ms, bool gamma_enable, bool auto_hdr);\n"
      "  bool auto_hdr_ = false;   /* azur auto-hdr */\n"
      "  float auto_hdr_peak_ = 4.0f;\n"
      "  float auto_hdr_paper_ = 1.0f;\n"
      "  float auto_hdr_paper_min_ = 0.75f;\n"
      "  float auto_hdr_saturation_ = 1.15f;\n"
      "  char auto_hdr_status_[96] = {};\n")
patch(pres_h, "auto-hdr status api",
      "  void changeGammaRamp(const DXMTGammaRamp *gamma_ramp);\n",
      "  void changeGammaRamp(const DXMTGammaRamp *gamma_ramp);\n\n"
      "  /* azur auto-hdr: one line for the Metal HUD, nullptr when auto HDR is off */\n"
      "  const char *autoHdrStatus() const { return auto_hdr_ && auto_hdr_status_[0] ? auto_hdr_status_ : nullptr; }\n")

patch(pres, "auto-hdr include",
      "#include <algorithm>\n",
      "#include <algorithm>\n#include <cstdio>\n#include <cstdlib>\n")
patch(pres, "auto-hdr env",
      "  gamma_lut_texture_ = device.newTexture(texture_info);\n}\n",
      "  gamma_lut_texture_ = device.newTexture(texture_info);\n"
      "\n"
      "  /* azur auto-hdr: see runtime/patches/dxmt-apply.py in azur-promilia-launcher */\n"
      "  if (const char *v = getenv(\"DXMT_AUTO_HDR\"); v && *v && *v != '0') {\n"
      "    auto_hdr_ = true;\n"
      "    if (const char *p = getenv(\"DXMT_AUTO_HDR_PEAK\"); p && *p)\n"
      "      auto_hdr_peak_ = std::clamp((float)atof(p), 1.0f, 16.0f);\n"
      "    if (const char *p = getenv(\"DXMT_AUTO_HDR_PAPER\"); p && *p)\n"
      "      auto_hdr_paper_ = std::clamp((float)atof(p), 0.5f, 4.0f);\n"
      "    if (const char *p = getenv(\"DXMT_AUTO_HDR_PAPER_MIN\"); p && *p)\n"
      "      auto_hdr_paper_min_ = std::clamp((float)atof(p), 0.3f, 1.0f);\n"
      "    if (const char *p = getenv(\"DXMT_AUTO_HDR_SATURATION\"); p && *p)\n"
      "      auto_hdr_saturation_ = std::clamp((float)atof(p), 1.0f, 1.6f);\n"
      "  }\n"
      "}\n")
patch(pres, "auto-hdr layer format",
      "  layer_props_.pixel_format = Forget_sRGB(format);\n",
      "  /* azur auto-hdr: an SDR swapchain is shown on a half-float EDR layer */\n"
      "  layer_props_.pixel_format = (auto_hdr_ && !(WMT_COLORSPACE_IS_HDR(colorspace)))\n"
      "      ? WMTPixelFormatRGBA16Float : Forget_sRGB(format);\n")
patch(pres, "auto-hdr colorspace",
      "  auto final_colorspace = display_setting_version_ > 0 ? display_colorspace_ : colorspace_;\n"
      "  auto is_hdr = WMT_COLORSPACE_IS_HDR(final_colorspace);\n",
      "  auto final_colorspace = display_setting_version_ > 0 ? display_colorspace_ : colorspace_;\n"
      "  bool auto_hdr = auto_hdr_ && !(WMT_COLORSPACE_IS_HDR(final_colorspace));  /* azur auto-hdr (the macro is unparenthesised) */\n"
      "  if (auto_hdr)\n"
      "    final_colorspace = WMTColorSpaceHDR_scRGB;\n"
      "  auto is_hdr = WMT_COLORSPACE_IS_HDR(final_colorspace);\n")
patch(pres, "auto-hdr pipeline",
      "    buildRenderPipelineState(final_colorspace == WMTColorSpaceHDR_PQ, is_hdr && hdr_metadata != nullptr, sample_count_ > 1, gamma_version_ != 0);\n",
      "    layer_props_.pixel_format = auto_hdr ? WMTPixelFormatRGBA16Float : Forget_sRGB(source_format_);  /* azur auto-hdr */\n"
      "    buildRenderPipelineState(final_colorspace == WMTColorSpaceHDR_PQ, !auto_hdr && is_hdr && hdr_metadata != nullptr,\n"
      "                             sample_count_ > 1, gamma_version_ != 0, auto_hdr);\n")
patch(pres, "auto-hdr present metadata",
      "  if (final_colorspace == WMTColorSpaceHDR_scRGB)\n    metadata.edr_scale *= 0.8;\n",
      "  if (final_colorspace == WMTColorSpaceHDR_scRGB)\n    metadata.edr_scale *= 0.8;\n"
      "\n"
      "  /* azur auto-hdr: highlights go up to peak x SDR white, never past the EDR headroom macOS gives now.\n"
      "   * When the screen is bright and the headroom small, SDR white is lowered (not below paper_min) so\n"
      "   * highlights still stand out by up to 2.5x. */\n"
      "  metadata.auto_hdr_peak = 1.0f;\n"
      "  metadata.auto_hdr_paper = 1.0f;\n"
      "  metadata.auto_hdr_saturation = 1.0f;\n"
      "  if (auto_hdr) {\n"
      "    float headroom = std::max(1.0f, (float)display_edr_value_.maximum_edr_color_component_value);\n"
      "    float want = std::min(auto_hdr_peak_, 2.5f);\n"
      "    float paper = auto_hdr_paper_;\n"
      "    if (headroom < paper * want)\n"
      "      paper = std::max(auto_hdr_paper_min_, headroom / want);\n"
      "    paper = std::min(paper, headroom);\n"
      "    metadata.auto_hdr_paper = paper;\n"
      "    metadata.auto_hdr_peak = std::max(paper, std::min(auto_hdr_peak_ * paper, headroom));\n"
      "    metadata.auto_hdr_saturation = auto_hdr_saturation_;\n"
      "    metadata.edr_scale = 1.0f;\n"
      "    snprintf(auto_hdr_status_, sizeof(auto_hdr_status_), \"Auto HDR: room x%.1f white %.2f peak x%.1f\",\n"
      "             headroom, paper, metadata.auto_hdr_peak);\n"
      "  }\n")
patch(pres, "auto-hdr fc index",
      "constexpr uint32_t kPresentFCIndex_GammaEnabled = 0x105;\n",
      "constexpr uint32_t kPresentFCIndex_GammaEnabled = 0x105;\n"
      "constexpr uint32_t kPresentFCIndex_AutoHDR = 0x106;  /* azur auto-hdr */\n")
patch(pres, "auto-hdr build signature",
      "Presenter::buildRenderPipelineState(bool is_pq, bool with_hdr_metadata, bool is_ms, bool gamma_enable) {\n",
      "Presenter::buildRenderPipelineState(bool is_pq, bool with_hdr_metadata, bool is_ms, bool gamma_enable, bool auto_hdr) {\n")
patch(pres, "auto-hdr constants",
      "  WMTFunctionConstant constants[6];\n",
      "  WMTFunctionConstant constants[7];\n")
patch(pres, "auto-hdr constant value",
      "  constants[5].index = kPresentFCIndex_GammaEnabled;\n",
      "  constants[5].index = kPresentFCIndex_GammaEnabled;\n"
      "  constants[6].data.set(auto_hdr ? &true_data : &false_data);  /* azur auto-hdr */\n"
      "  constants[6].type = WMTDataTypeBool;\n"
      "  constants[6].index = kPresentFCIndex_AutoHDR;\n")

hud_h = "src/dxmt/dxmt_hud_state.hpp"
hud = "src/dxmt/dxmt_hud_state.cpp"
patch(hud_h, "auto-hdr hud api",
      "  void end();\n",
      "  void end();\n\n"
      "  /* azur: one extra Metal HUD line that also shows in release builds */\n"
      "  void setExtraLine(const char *text);\n")
patch(hud_h, "auto-hdr hud members",
      "  unsigned current_line_;\n",
      "  unsigned current_line_;\n"
      "  WMT::Reference<WMT::String> extra_label_;\n"
      "  bool extra_added_ = false;\n"
      "  std::string extra_text_;\n")
patch(hud, "auto-hdr hud line",
      "} // namespace dxmt",
      "void\n"
      "HUDState::setExtraLine(const char *text) {  /* azur */\n"
      "  using namespace WMT;\n"
      "  if (!text || extra_text_ == text)\n"
      "    return;\n"
      "  extra_text_ = text;\n"
      "  auto pool = MakeAutoreleasePool();\n"
      "  if (!extra_added_) {\n"
      "    extra_label_ = MakeString(\"com.github.3shain.dxmt-azur\", WMTUTF8StringEncoding);\n"
      "    hud_.addLabel(extra_label_, line_labels_.front());\n"
      "    extra_added_ = true;\n"
      "  }\n"
      "  hud_.updateLabel(extra_label_, String::string(text, WMTUTF8StringEncoding));\n"
      "}\n\n"
      "} // namespace dxmt")
patch("src/d3d11/d3d11_swapchain.cpp", "azur hud line",
      "  void UpdateStatistics(const FrameStatisticsContainer& statistics, uint64_t frame_id) {\n"
      "    hud.begin();\n",
      "  void UpdateStatistics(const FrameStatisticsContainer& statistics, uint64_t frame_id) {\n"
      "    {  /* azur: frame pacing (and auto HDR) line, shown in release builds too */\n"
      "      auto &avg = statistics.average();\n"
      "      const char *hdr_status = presenter ? presenter->autoHdrStatus() : nullptr;\n"
      "      hud.setExtraLine(std::format(\n"
      "          \"{}{}latency {}  present wait {:4.1f}ms  drawable wait {:4.1f}ms\",\n"
      "          hdr_status ? hdr_status : \"\", hdr_status ? \" | \" : \"\",\n"
      "          statistics.at(frame_id - 1).latency,\n"
      "          std::min(avg.present_latency_interval.count() / 1000000.0, 99.9),\n"
      "          std::min(avg.drawable_blocking_interval.count() / 1000000.0, 99.9)).c_str());\n"
      "      /* DXMT_PACING_LOG=1: the same numbers in the DXMT log once a second (the HUD line does not\n"
      "       * show up on every macOS) */\n"
      "      static const bool pacing_log = [] { const char *v = getenv(\"DXMT_PACING_LOG\"); return v && *v && *v != '0'; }();\n"
      "      /* the game's render size, logged whenever it changes (custom resolution check) */\n"
      "      static UINT logged_w = 0, logged_h = 0;\n"
      "      if (desc_.Width != logged_w || desc_.Height != logged_h) {\n"
      "        logged_w = desc_.Width;\n"
      "        logged_h = desc_.Height;\n"
      "        Logger::err(std::format(\"azur swapchain: {}x{}\", logged_w, logged_h));\n"
      "      }\n"
      "      static auto pacing_t0 = std::chrono::steady_clock::now();\n"
      "      if (pacing_log && frame_id % 60 == 0) {\n"
      "        auto now = std::chrono::steady_clock::now();\n"
      "        double fps = 60.0 / std::max(std::chrono::duration<double>(now - pacing_t0).count(), 1e-3);\n"
      "        pacing_t0 = now;\n"
      "        Logger::err(std::format(\n"
      "            \"azur pacing: fps {:.1f} latency {} present wait {:.1f}ms drawable wait {:.1f}ms sync {} {:.1f}ms commit {:.1f}ms encode {:.1f}+{:.1f}ms cmdbufs {}\",\n"
      "            fps, statistics.at(frame_id - 1).latency, avg.present_latency_interval.count() / 1000000.0,\n"
      "            avg.drawable_blocking_interval.count() / 1000000.0, statistics.at(frame_id - 1).sync_count,\n"
      "            avg.sync_interval.count() / 1000000.0, avg.commit_interval.count() / 1000000.0,\n"
      "            avg.encode_prepare_interval.count() / 1000000.0, avg.encode_flush_interval.count() / 1000000.0,\n"
      "            statistics.at(frame_id - 1).command_buffer_count));\n"
      "      }\n"
      "    }\n"
      "    hud.begin();\n")

# 6. min-frame-latency: DXMT_MIN_FRAME_LATENCY=N keeps the device's frame latency at N or more.
#    With latency 1 (what a game asks for to cut input lag) the CPU waits for the previous frame's
#    GPU work after every Present, so CPU and GPU take turns and both sit half idle.
patch("src/d3d11/d3d11_device.cpp", "min-frame-latency",
      "  HRESULT STDMETHODCALLTYPE SetMaximumFrameLatency(UINT MaxLatency) override {\n"
      "    cmd_queue_.SetMaxLatency(MaxLatency);\n",
      "  HRESULT STDMETHODCALLTYPE SetMaximumFrameLatency(UINT MaxLatency) override {\n"
      "    /* azur min-frame-latency: see runtime/patches/dxmt-apply.py in azur-promilia-launcher */\n"
      "    static const UINT min_latency = [] {\n"
      "      const char *v = getenv(\"DXMT_MIN_FRAME_LATENCY\");\n"
      "      return v && *v ? (UINT)std::clamp(atoi(v), 1, 4) : 1u;\n"
      "    }();\n"
      "    if (MaxLatency && MaxLatency < min_latency)\n"
      "      MaxLatency = min_latency;\n"
      "    cmd_queue_.SetMaxLatency(MaxLatency);\n")

patch(metal, "auto-hdr fc",
      "constant bool present_gamma_enabled [[function_constant(kPresentFCIndex_GammaEnabled)]];\n",
      "constant bool present_gamma_enabled [[function_constant(kPresentFCIndex_GammaEnabled)]];\n"
      "constexpr constant uint kPresentFCIndex_AutoHDR = 0x106;  /* azur auto-hdr */\n"
      "constant bool present_auto_hdr [[function_constant(kPresentFCIndex_AutoHDR)]];\n")
patch(metal, "auto-hdr metal metadata",
      "struct DXMTPresentMetadata {\n  float edr_scale;\n  float max_content_luminance;\n  float max_display_luminance;\n};",
      "struct DXMTPresentMetadata {\n  float edr_scale;\n  float max_content_luminance;\n  float max_display_luminance;\n"
      "  float auto_hdr_peak;   /* azur auto-hdr */\n  float auto_hdr_paper;\n  float auto_hdr_saturation;\n};")
patch(metal, "auto-hdr from_srgb",
      "float3 to_srgb(float3 linear) {\n",
      "float3 from_srgb(float3 v) {  /* azur auto-hdr */\n"
      "  return select(pow((v + 0.055) / 1.055, 2.4), v / 12.92, v < 0.04045);\n"
      "}\n\n"
      "float3 to_srgb(float3 linear) {\n")
patch(metal, "auto-hdr shader",
      "  float edr_scale = meta.edr_scale;\n  if (present_backbuffer_is_srgb)\n",
      "  if (present_auto_hdr) {\n"
      "    /* azur auto-hdr: SDR -> extended linear sRGB for an EDR layer. Below the knee the image keeps\n"
      "     * its SDR brightness (x paper white); above it highlights rise smoothly to peak x SDR white. */\n"
      "    float3 lin = present_backbuffer_is_srgb ? max(output_rgb, 0.0) : from_srgb(saturate(output_rgb));\n"
      "    float y = lin.r * 0.2126 + lin.g * 0.7152 + lin.b * 0.0722;\n"
      "    /* wider colours: push chroma out past sRGB (extended sRGB reaches the display's P3 gamut) */\n"
      "    lin = y + (lin - y) * meta.auto_hdr_saturation;\n"
      "    float t = saturate((y - 0.5) / 0.5);\n"
      "    float y_hdr = y * meta.auto_hdr_paper + (meta.auto_hdr_peak - meta.auto_hdr_paper) * t * t;\n"
      "    lin *= y > 1e-5 ? y_hdr / y : meta.auto_hdr_paper;\n"
      "    return float4(lin, output.w);\n"
      "  }\n"
      "  float edr_scale = meta.edr_scale;\n  if (present_backbuffer_is_srgb)\n")

# 7. display-desc-cache: the display's colour gamut is cached, and nothing leaks per call
unix = "src/winemetal/unix/winemetal_unix.c"
patch(unix, "display-desc-cache release tag",
      "  if (!tag_data)\n    return false;\n"
      "  if (CFDataGetLength(tag_data) != sizeof(icc_XYZ_t))\n    return false;\n"
      "  icc_XYZ_t *data = (icc_XYZ_t *)CFDataGetBytePtr(tag_data);\n"
      "  if (data->sig != 0x205a5958)\n    return false;\n"
      "  double X = (int32_t)__builtin_bswap32(data->x) / 65536.0;\n"
      "  double Y = (int32_t)__builtin_bswap32(data->y) / 65536.0;\n"
      "  double Z = (int32_t)__builtin_bswap32(data->z) / 65536.0;\n"
      "  *out_x = X / (X + Y + Z);\n"
      "  *out_y = Y / (X + Y + Z);\n"
      "  return true;\n",
      "  if (!tag_data)\n    return false;\n"
      "  bool ok = false; /* azur display-desc-cache: the tag used to leak on every call */\n"
      "  if (CFDataGetLength(tag_data) == sizeof(icc_XYZ_t)) {\n"
      "    icc_XYZ_t *data = (icc_XYZ_t *)CFDataGetBytePtr(tag_data);\n"
      "    if (data->sig == 0x205a5958) {\n"
      "      double X = (int32_t)__builtin_bswap32(data->x) / 65536.0;\n"
      "      double Y = (int32_t)__builtin_bswap32(data->y) / 65536.0;\n"
      "      double Z = (int32_t)__builtin_bswap32(data->z) / 65536.0;\n"
      "      *out_x = X / (X + Y + Z);\n"
      "      *out_y = Y / (X + Y + Z);\n"
      "      ok = true;\n"
      "    }\n"
      "  }\n"
      "  CFRelease(tag_data);\n"
      "  return ok;\n")
patch(unix, "display-desc-cache",
      "  struct WMTDisplayDescription *desc_out = params->arg.ptr;\n"
      "  ColorSyncProfileRef profile = ColorSyncProfileCreateWithDisplayID(display_id);\n"
      "  if (!profile || !GetDisplayColorGamut(profile, desc_out))\n"
      "    GetDisplayColorGamut(ColorSyncProfileCreateWithName(kColorSyncGenericRGBProfile), desc_out);\n"
      "  NSScreen *screen = GetNSScreenForDisplayID(display_id);\n"
      "  if (screen) {\n"
      "    desc_out->maximum_edr_color_component_value = [screen maximumExtendedDynamicRangeColorComponentValue];\n"
      "    desc_out->maximum_reference_edr_color_component_value =\n"
      "        [screen maximumReferenceExtendedDynamicRangeColorComponentValue];\n"
      "    desc_out->maximum_potential_edr_color_component_value =\n"
      "        [screen maximumPotentialExtendedDynamicRangeColorComponentValue];\n"
      "  } else {\n"
      "    desc_out->maximum_edr_color_component_value = 1.0;\n"
      "    desc_out->maximum_reference_edr_color_component_value = 0.0;\n"
      "    desc_out->maximum_potential_edr_color_component_value = 1.0;\n"
      "  }\n"
      "  return STATUS_SUCCESS;\n",
      "  struct WMTDisplayDescription *desc_out = params->arg.ptr;\n"
      "  azur_get_display_gamut(display_id, desc_out);\n"
      "  @autoreleasepool { /* azur display-desc-cache: the NSScreen objects used to pile up on the calling thread */\n"
      "    NSScreen *screen = GetNSScreenForDisplayID(display_id);\n"
      "    if (screen) {\n"
      "      desc_out->maximum_edr_color_component_value = [screen maximumExtendedDynamicRangeColorComponentValue];\n"
      "      desc_out->maximum_reference_edr_color_component_value =\n"
      "          [screen maximumReferenceExtendedDynamicRangeColorComponentValue];\n"
      "      desc_out->maximum_potential_edr_color_component_value =\n"
      "          [screen maximumPotentialExtendedDynamicRangeColorComponentValue];\n"
      "    } else {\n"
      "      desc_out->maximum_edr_color_component_value = 1.0;\n"
      "      desc_out->maximum_reference_edr_color_component_value = 0.0;\n"
      "      desc_out->maximum_potential_edr_color_component_value = 1.0;\n"
      "    }\n"
      "  }\n"
      "  return STATUS_SUCCESS;\n")
patch(unix, "display-desc-cache helper",
      "static NTSTATUS\n_WMTGetDisplayDescription(void *obj) {\n",
      "/* azur display-desc-cache: see runtime/patches/dxmt-apply.py in azur-promilia-launcher.\n"
      " * Unity creates a DXGI output every frame; asking ColorSync for the display profile each time\n"
      " * costs an XPC round trip on the game's main thread. Keep the gamut of each display for a while. */\n"
      "#include <os/lock.h>\n"
      "#include <time.h>\n"
      "#define AZUR_GAMUT_SIZE offsetof(struct WMTDisplayDescription, maximum_edr_color_component_value)\n"
      "static struct {\n"
      "  CGDirectDisplayID display_id;\n"
      "  bool valid;\n"
      "  uint64_t time_ns;\n"
      "  struct WMTDisplayDescription desc;\n"
      "} azur_gamut_cache[4];\n"
      "static os_unfair_lock azur_gamut_lock = OS_UNFAIR_LOCK_INIT;\n"
      "\n"
      "static void\n"
      "azur_get_display_gamut(CGDirectDisplayID display_id, struct WMTDisplayDescription *desc_out) {\n"
      "  static _Atomic int64_t ttl_ms = -1;\n"
      "  int64_t ttl = atomic_load(&ttl_ms);\n"
      "  if (ttl < 0) {\n"
      "    const char *v = getenv(\"DXMT_DISPLAY_DESC_CACHE_MS\");\n"
      "    ttl = v && *v ? atoll(v) : 0;\n"
      "    if (ttl < 0) ttl = 0;\n"
      "    atomic_store(&ttl_ms, ttl);\n"
      "  }\n"
      "  uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);\n"
      "  if (ttl) {\n"
      "    bool hit = false;\n"
      "    os_unfair_lock_lock(&azur_gamut_lock);\n"
      "    for (int i = 0; i < 4; i++) {\n"
      "      if (azur_gamut_cache[i].valid && azur_gamut_cache[i].display_id == display_id &&\n"
      "          now - azur_gamut_cache[i].time_ns < (uint64_t)ttl * 1000000) {\n"
      "        memcpy(desc_out, &azur_gamut_cache[i].desc, AZUR_GAMUT_SIZE);\n"
      "        hit = true;\n"
      "        break;\n"
      "      }\n"
      "    }\n"
      "    os_unfair_lock_unlock(&azur_gamut_lock);\n"
      "    if (hit)\n"
      "      return;\n"
      "  }\n"
      "  ColorSyncProfileRef profile = ColorSyncProfileCreateWithDisplayID(display_id);\n"
      "  bool ok = profile && GetDisplayColorGamut(profile, desc_out);\n"
      "  if (profile)\n"
      "    CFRelease(profile);\n"
      "  if (!ok) {\n"
      "    profile = ColorSyncProfileCreateWithName(kColorSyncGenericRGBProfile);\n"
      "    if (profile) {\n"
      "      GetDisplayColorGamut(profile, desc_out);\n"
      "      CFRelease(profile);\n"
      "    }\n"
      "  }\n"
      "  if (!ttl)\n"
      "    return;\n"
      "  os_unfair_lock_lock(&azur_gamut_lock);\n"
      "  int slot = -1; /* this display's entry, else a free one, else the oldest */\n"
      "  for (int i = 0; i < 4 && slot < 0; i++)\n"
      "    if (azur_gamut_cache[i].valid && azur_gamut_cache[i].display_id == display_id)\n"
      "      slot = i;\n"
      "  for (int i = 0; i < 4 && slot < 0; i++)\n"
      "    if (!azur_gamut_cache[i].valid)\n"
      "      slot = i;\n"
      "  if (slot < 0) {\n"
      "    slot = 0;\n"
      "    for (int i = 1; i < 4; i++)\n"
      "      if (azur_gamut_cache[i].time_ns < azur_gamut_cache[slot].time_ns)\n"
      "        slot = i;\n"
      "  }\n"
      "  azur_gamut_cache[slot].display_id = display_id;\n"
      "  azur_gamut_cache[slot].valid = true;\n"
      "  azur_gamut_cache[slot].time_ns = now;\n"
      "  memcpy(&azur_gamut_cache[slot].desc, desc_out, AZUR_GAMUT_SIZE);\n"
      "  os_unfair_lock_unlock(&azur_gamut_lock);\n"
      "}\n"
      "\n"
      "static NTSTATUS\n_WMTGetDisplayDescription(void *obj) {\n")

# ---------------------------------------------------------------- 8. dxgi-output-count
patch("src/dxgi/dxgi_output.cpp", "dxgi-output-count includes",
      """#include <algorithm>
#include <numeric>
""",
      """#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <format>
#include <numeric>
""")

patch("src/dxgi/dxgi_output.cpp", "dxgi-output-count",
      """      : adapter_(adapter), monitor_(monitor), options_(options) {
    WMTGetDisplayDescription(monitor_ == wsi::getDefaultMonitor()""",
      """      : adapter_(adapter), monitor_(monitor), options_(options) {
    {  /* azur dxgi-output-count: see runtime/patches/dxmt-apply.py in azur-promilia-launcher */
      static const bool pacing_log = [] { const char *v = getenv("DXMT_PACING_LOG"); return v && *v && *v != '0'; }();
      if (pacing_log) {
        static std::atomic<uint32_t> created{0};
        static std::atomic<int64_t> last_ms{0};
        uint32_t n = ++created;
        if ((n & 255) == 0) {
          int64_t now = std::chrono::duration_cast<std::chrono::milliseconds>(
              std::chrono::steady_clock::now().time_since_epoch()).count();
          int64_t prev = last_ms.exchange(now);
          if (prev)
            Logger::err(std::format("azur dxgi outputs: {} created, {:.1f}/s", n,
                                    256000.0 / double(std::max<int64_t>(now - prev, 1))));
        }
      }
    }
    WMTGetDisplayDescription(monitor_ == wsi::getDefaultMonitor()""")

# ---------------------------------------------------------------- 9. log-flush
patch("src/util/log/log.cpp", "log-flush",
      "      if (m_fileStream)\n"
      "        m_fileStream << adjusted;\n",
      "      if (m_fileStream) {\n"
      "        m_fileStream << adjusted;\n"
      "        /* azur log-flush: see runtime/patches/dxmt-apply.py (9) in azur-promilia-launcher.\n"
      "         * Errors and the azur lines must be on disk if the game crashes or is killed. */\n"
      "        if (level >= LogLevel::Error)\n"
      "          m_fileStream.flush();\n"
      "      }\n")

# ---------------------------------------------------------------- 10. staging-cap
init_cpp = "src/dxmt/dxmt_resource_initializer.cpp"
init_hpp = "src/dxmt/dxmt_resource_initializer.hpp"

patch("src/dxmt/dxmt_ring_bump_allocator.hpp", "staging-cap fits",
      """  void free_blocks(uint64_t coherent_id);

private:
""",
      """  void free_blocks(uint64_t coherent_id);

  // azur staging-cap: see runtime/patches/dxmt-apply.py (10) in azur-promilia-launcher.
  // True when the next allocate() fits in the newest block, so no new or reused block is needed.
  bool
  fits(size_t size, size_t alignment) {
    std::lock_guard<mutex> lock(mutex_);
    return !fifo.empty() && align(fifo.back().allocated_size, alignment) + size <= fifo.back().total_size;
  }

private:
""")

patch(init_hpp, "staging-cap members",
      """  bool retainAllocation(Allocation *allocation);

  uint64_t current_seq_id_ = 1;
""",
      """  bool retainAllocation(Allocation *allocation);

  // azur staging-cap: see runtime/patches/dxmt-apply.py (10) in azur-promilia-launcher. 0 = upstream behaviour
  size_t staging_cap_ = 0;
  size_t pending_gpu_bytes_ = 0;

  uint64_t current_seq_id_ = 1;
""")

patch(init_cpp, "staging-cap include",
      '#include "dxmt_format.hpp"\n#include "util_math.hpp"\n',
      '#include "dxmt_format.hpp"\n#include "util_env.hpp"\n#include "util_math.hpp"\n')

patch(init_cpp, "staging-cap switch",
      """  cpu_command_heap = malloc(cpu_command_heap_size);
  reset();
}
""",
      """  cpu_command_heap = malloc(cpu_command_heap_size);
  // azur staging-cap: see runtime/patches/dxmt-apply.py (10) in azur-promilia-launcher.
  // Send the pending uploads to the GPU every DXMT_STAGING_CAP_MB megabytes, not only at the next command chunk.
  {
    auto cap = env::getEnvVar("DXMT_STAGING_CAP_MB");
    if (!cap.empty()) {
      try {
        long long mb = std::stoll(cap);
        if (mb > 0 && mb <= 4096)
          staging_cap_ = (size_t)mb << 20;
      } catch (...) {
      }
    }
  }
  reset();
}
""")

patch(init_cpp, "staging-cap flush",
      """  std::lock_guard<dxmt::mutex> lock(mutex_);
  do {
    RETAIN(allocation);
    ALLOC_BLIT(wmtcmd_blit_copy_from_buffer_to_texture, copy);
    ALLOC_GPU(temp, total_bytes_needed);
""",
      """  std::lock_guard<dxmt::mutex> lock(mutex_);
  // azur staging-cap: send what is pending first if this upload would take it over the cap
  if (staging_cap_ && pending_gpu_bytes_ && pending_gpu_bytes_ + total_bytes_needed > staging_cap_)
    flushInternal();
  do {
    RETAIN(allocation);
    ALLOC_BLIT(wmtcmd_blit_copy_from_buffer_to_texture, copy);
    ALLOC_GPU(temp, total_bytes_needed);
""")

patch(init_cpp, "staging-cap reset",
      """ResourceInitializer::reset() {
  cpu_command_heap_offset = 0;
""",
      """ResourceInitializer::reset() {
  cpu_command_heap_offset = 0;
  pending_gpu_bytes_ = 0; /* azur staging-cap */
""")

patch(init_cpp, "staging-cap reuse",
      """ResourceInitializer::allocateGpuHeap(size_t size, size_t &offset) {
  auto [block, offset_] = gpu_command_heap_allocator.allocate(
      current_seq_id_, cached_coherent_seq_id, size, kResourceInitializerGpuUploadHeapAlignment
  );
  offset = offset_;
  return block.buffer;
""",
      """ResourceInitializer::allocateGpuHeap(size_t size, size_t &offset) {
  // azur staging-cap: another block is about to be taken, so read how far the GPU got first;
  // then a block whose uploads have finished is reused instead of a new one being allocated
  if (staging_cap_ && !gpu_command_heap_allocator.fits(size, kResourceInitializerGpuUploadHeapAlignment))
    cached_coherent_seq_id = upload_queue_event_.signaledValue();
  auto [block, offset_] = gpu_command_heap_allocator.allocate(
      current_seq_id_, cached_coherent_seq_id, size, kResourceInitializerGpuUploadHeapAlignment
  );
  offset = offset_;
  pending_gpu_bytes_ += size;
  return block.buffer;
""")

# ---------------------------------------------------------------- 11. hidden-fps
patch(unix, "hidden-fps",
      """static NTSTATUS
_MetalLayer_nextDrawable(void *obj) {
  struct unixcall_generic_obj_obj_ret *params = obj;
  params->ret = (obj_handle_t)[(CAMetalLayer *)params->handle nextDrawable];
  return STATUS_SUCCESS;
}
""",
      """/* azur hidden-fps: see runtime/patches/dxmt-apply.py (11) in azur-promilia-launcher.
 * DXMT_HIDDEN_FPS=N: while macOS says that no part of the window showing a layer can be seen
 * (checked for a minimized and for a fully covered window), its frames are paced here, where a
 * frame takes its drawable: not at all for the first second, to 2N a second for the rest of the
 * first minute (a load the player waits out behind another window is slowed less), to N after
 * that. Unset or 0: none of this runs.
 * DXMT_HIDDEN_BEAT=<file>: touched once a second while frames are paced, so a watcher that judges
 * the game by its CPU use can tell a slowed game from a stuck one.
 * Each change is logged with NSLog, which gives the line the same time and process prefix as the
 * Metal HUD's frame lines on stderr: the launcher's frame record leaves the paced spans out. */
#include <errno.h>
#include <fcntl.h>
#include <os/lock.h>
#include <sys/event.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define AZUR_HIDDEN_SLOTS 4
struct azur_hidden_slot {
  _Atomic(void *) layer;   /* the CAMetalLayer this slot follows, NULL when free (never retained) */
  void *view;              /* its view, only compared when a view is released */
  int users;               /* swap chains sharing that view (one window gives one view) */
  atomic_int hidden;       /* set on the main thread: 1 while the window cannot be seen */
  atomic_int poll_pending; /* a visibility check is queued on the main thread */
  /* the rest is only touched by the thread that presents the layer */
  uint64_t last_poll_ns, last_frame_ns, hidden_since_ns, last_beat_ns;
  int pacing;              /* the rate frames are paced to now, 0 while they are not */
  int kq1;                 /* kqueue of the waits + 1: 0 before the first wait, -1 if there is none; kept for good */
};
static struct azur_hidden_slot azur_hidden_slots[AZUR_HIDDEN_SLOTS];
static os_unfair_lock azur_hidden_lock = OS_UNFAIR_LOCK_INIT;

static int
azur_hidden_fps(void) {
  static atomic_int cached = -1;
  int fps = atomic_load(&cached);
  if (fps < 0) {
    const char *v = getenv("DXMT_HIDDEN_FPS");
    fps = v && *v ? atoi(v) : 0;
    if (fps < 0 || fps > 1000)
      fps = 0;
    atomic_store(&cached, fps);
  }
  return fps;
}

static void
azur_hidden_watch(void *layer, void *view) {
  if (!layer || !azur_hidden_fps())
    return;
  os_unfair_lock_lock(&azur_hidden_lock);
  struct azur_hidden_slot *slot = NULL;
  for (int i = 0; i < AZUR_HIDDEN_SLOTS && !slot; i++)
    if (atomic_load(&azur_hidden_slots[i].layer) == layer)
      slot = &azur_hidden_slots[i];
  if (slot) {
    slot->users++;
  } else {
    for (int i = 0; i < AZUR_HIDDEN_SLOTS && !slot; i++)
      if (!atomic_load(&azur_hidden_slots[i].layer))
        slot = &azur_hidden_slots[i];
    if (slot) { /* with every slot taken the layer is simply never paced */
      slot->view = view;
      slot->users = 1;
      atomic_store(&slot->hidden, 0);
      slot->last_poll_ns = slot->last_frame_ns = slot->hidden_since_ns = slot->last_beat_ns = 0;
      slot->pacing = 0;
      atomic_store(&slot->layer, layer);
    }
  }
  os_unfair_lock_unlock(&azur_hidden_lock);
}

static void
azur_hidden_unwatch(void *view) {
  if (!view || !azur_hidden_fps())
    return;
  os_unfair_lock_lock(&azur_hidden_lock);
  for (int i = 0; i < AZUR_HIDDEN_SLOTS; i++) {
    struct azur_hidden_slot *slot = &azur_hidden_slots[i];
    if (slot->view == view && atomic_load(&slot->layer) && --slot->users <= 0) {
      slot->view = NULL;
      atomic_store(&slot->layer, NULL);
    }
  }
  os_unfair_lock_unlock(&azur_hidden_lock);
}

static void
azur_hidden_poll(struct azur_hidden_slot *slot, CAMetalLayer *layer) {
  if (atomic_exchange(&slot->poll_pending, 1))
    return;
  dispatch_async(dispatch_get_main_queue(), ^{
    int hidden = 0;
    id owner = layer.delegate; /* the view this layer backs; nil once that view is gone */
    if ([owner isKindOfClass:[NSView class]]) {
      NSWindow *window = [(NSView *)owner window];
      if (window)
        hidden = !([window occlusionState] & NSWindowOcclusionStateVisible);
    }
    if (atomic_load(&slot->layer) == (void *)layer)
      atomic_store(&slot->hidden, hidden);
    atomic_store(&slot->poll_pending, 0);
  });
}

static void
azur_hidden_beat(void) {
  static _Atomic(const char *) cached;
  static atomic_int looked;
  const char *path = atomic_load(&cached);
  if (!atomic_load(&looked)) {
    const char *v = getenv("DXMT_HIDDEN_BEAT");
    path = v && *v == '/' ? strdup(v) : NULL;
    atomic_store(&cached, path);
    atomic_store(&looked, 1);
  }
  if (!path)
    return;
  if (utimes(path, NULL) != 0) {
    int fd = open(path, O_WRONLY | O_CREAT, 0644);
    if (fd >= 0)
      close(fd);
  }
}

/* macOS delays the ordinary timed waits of an app none of whose windows can be seen. From about half
 * a minute on, a 63 ms nanosleep, mach_wait_until or pthread_cond_timedwait came back 37 to 61 ms late
 * on average and 75 ms at worst, and three 21 ms sleeps in a row 87 to 179 ms late (222 ms at worst):
 * too late to pace frames with. A kevent timer marked critical is not delayed: in the same run it was
 * 0.2 ms late at most on average. */
static void
azur_hidden_sleep(struct azur_hidden_slot *slot, uint64_t ns) {
  if (!slot->kq1) {
    int kq = kqueue();
    slot->kq1 = kq >= 0 ? kq + 1 : -1;
  }
  if (slot->kq1 > 0) {
    struct kevent64_s ev;
    EV_SET64(&ev, 1, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_CRITICAL | NOTE_NSECONDS, (int64_t)ns, 0, 0, 0);
    int n = kevent64(slot->kq1 - 1, &ev, 1, &ev, 1, 0, NULL);
    if ((n == 1 && !(ev.flags & EV_ERROR)) || (n < 0 && errno == EINTR))
      return; /* slept, or a signal came: the caller reads the clock again either way */
  }
  struct timespec ts = {0, (long)ns};
  nanosleep(&ts, NULL);
}

static void
azur_hidden_pace(CAMetalLayer *layer) {
  int fps = azur_hidden_fps();
  if (!fps)
    return;
  struct azur_hidden_slot *slot = NULL;
  for (int i = 0; i < AZUR_HIDDEN_SLOTS && !slot; i++)
    if (atomic_load(&azur_hidden_slots[i].layer) == (void *)layer)
      slot = &azur_hidden_slots[i];
  if (!slot)
    return;
  uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  int hidden = atomic_load(&slot->hidden);
  /* ask the main thread again: twice a second while visible, 20 times a second while hidden so the
   * first frames after the window comes back are not held */
  if (now - slot->last_poll_ns >= (hidden ? 50000000ull : 500000000ull)) {
    slot->last_poll_ns = now;
    azur_hidden_poll(slot, layer);
  }
  if (!hidden) {
    if (slot->pacing) {
      slot->pacing = 0;
      @autoreleasepool {
        NSLog(@"azur hidden-fps: window visible again");
      }
    }
    slot->hidden_since_ns = 0;
    slot->last_frame_ns = now;
    return;
  }
  if (!slot->hidden_since_ns)
    slot->hidden_since_ns = now;
  if (now - slot->hidden_since_ns < 1000000000ull) { /* a brief cover (Space switch, Mission Control) is left alone */
    slot->last_frame_ns = now;
    return;
  }
  int rate = now - slot->hidden_since_ns < 60000000000ull ? fps * 2 : fps;
  if (slot->pacing != rate) {
    slot->pacing = rate;
    @autoreleasepool {
      NSLog(@"azur hidden-fps: window not visible, %d frames a second", rate);
    }
  }
  uint64_t interval = 1000000000ull / (uint64_t)rate, due = slot->last_frame_ns + interval;
  int waited = 0;
  while (now < due && atomic_load(&slot->hidden)) {
    waited = 1;
    uint64_t left = due - now;
    azur_hidden_sleep(slot, left > 20000000ull ? 20000000ull : left); /* in slices, to see the window come back */
    now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (now - slot->last_poll_ns >= 50000000ull) {
      slot->last_poll_ns = now;
      azur_hidden_poll(slot, layer);
    }
  }
  /* a frame that waited counts from when it was due, so the waits' overshoot does not lower the rate */
  slot->last_frame_ns = waited && now - due < interval ? due : now;
  if (now - slot->last_beat_ns >= 1000000000ull) {
    slot->last_beat_ns = now;
    azur_hidden_beat();
  }
}

static NTSTATUS
_MetalLayer_nextDrawable(void *obj) {
  struct unixcall_generic_obj_obj_ret *params = obj;
  azur_hidden_pace((CAMetalLayer *)params->handle);
  params->ret = (obj_handle_t)[(CAMetalLayer *)params->handle nextDrawable];
  return STATUS_SUCCESS;
}
""")

patch(unix, "hidden-fps watch",
      """    if (view) {
      params->ret_layer = (obj_handle_t)pfn_macdrv_view_get_metal_layer(view);
    }
""",
      """    if (view) {
      params->ret_layer = (obj_handle_t)pfn_macdrv_view_get_metal_layer(view);
      azur_hidden_watch((void *)(uintptr_t)params->ret_layer, (void *)view); /* azur hidden-fps */
    }
""")

patch(unix, "hidden-fps unwatch",
      """  if (pfn_macdrv_view_release_metal_view)
    pfn_macdrv_view_release_metal_view((macdrv_metal_view)params->handle);
""",
      """  azur_hidden_unwatch((void *)(uintptr_t)params->handle); /* azur hidden-fps */
  if (pfn_macdrv_view_release_metal_view)
    pfn_macdrv_view_release_metal_view((macdrv_metal_view)params->handle);
""")

# A minimized window with a blit-model swap chain never reaches nextDrawable: Present returns
# DXGI_STATUS_OCCLUDED right away, so that path is paced in d3d11.dll itself.
swapchain = "src/d3d11/d3d11_swapchain.cpp"
patch(swapchain, "hidden-fps includes",
      '#include <atomic>\n#include <cfloat>\n#include <format>\n',
      '#include <algorithm>\n#include <atomic>\n#include <cfloat>\n#include <chrono>\n#include <cstdlib>\n#include <format>\n')

patch(swapchain, "hidden-fps occluded",
      """    if (hr == DXGI_STATUS_OCCLUDED) {
      // flush commands without presenting
      device_context_->Commit();
      return hr;
    }
""",
      """    if (hr == DXGI_STATUS_OCCLUDED) {
      // flush commands without presenting
      device_context_->Commit();
      if (int hidden_fps = AzurHiddenFps()) { /* azur hidden-fps: nothing is presented, so nothing else paces the game */
        lock.unlock();
        AzurHiddenWait(hidden_fps);
      }
      return hr;
    }
""")

patch(swapchain, "hidden-fps helpers",
      """  void UpdateStatistics(const FrameStatisticsContainer& statistics, uint64_t frame_id) {
""",
      """  /* azur hidden-fps: see runtime/patches/dxmt-apply.py (11) in azur-promilia-launcher.
   * A minimized window with a blit-model swap chain gets DXGI_STATUS_OCCLUDED and no present at all,
   * so the game ran as fast as it could. With DXMT_HIDDEN_FPS=N those calls are paced to 2N a second
   * for the first minute and to N after that (every other hidden window is paced the same way in
   * winemetal.so, where a frame takes its drawable). */
  static int AzurHiddenFps() {
    static const int fps = [] {
      const char *v = getenv("DXMT_HIDDEN_FPS");
      int n = v && *v ? atoi(v) : 0;
      return n > 0 && n <= 1000 ? n : 0;
    }();
    return fps;
  }

  static void AzurHiddenBeat() {
    /* DXMT_HIDDEN_BEAT is a unix path; Wine opens it as \\\\?\\unix\\<path> */
    static const std::wstring path = [] {
      std::string v = env::getEnvVar("DXMT_HIDDEN_BEAT");
      if (v.empty() || v[0] != '/')
        return std::wstring();
      std::wstring w = L"\\\\\\\\?\\\\unix" + str::tows(v.c_str());
      std::replace(w.begin(), w.end(), L'/', L'\\\\');
      return w;
    }();
    if (path.empty())
      return;
    HANDLE file = CreateFileW(path.c_str(), FILE_WRITE_ATTRIBUTES,
                              FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_ALWAYS,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE)
      return;
    FILETIME now;
    GetSystemTimeAsFileTime(&now);
    SetFileTime(file, nullptr, nullptr, &now);
    CloseHandle(file);
  }

  /* macOS delays the ordinary timed waits of an app none of whose windows can be seen, and Wine's
   * Sleep() is one: from about half a minute on it came back up to 75 ms late, and a minimized window
   * paced with it made 5.6 to 6.2 calls a second instead of 15. A waitable timer is counted by
   * wineserver, which is not such an app: 0.6 to 1.0 ms late on average in the same runs. */
  void AzurHiddenSleep(std::chrono::nanoseconds time) {
    if (!azur_hidden_timer_)
      azur_hidden_timer_ = CreateWaitableTimerW(nullptr, TRUE, nullptr);
    LARGE_INTEGER due;
    due.QuadPart = -(LONGLONG)(time.count() / 100);
    DWORD ms = (DWORD)(time.count() / 1000000);
    if (azur_hidden_timer_ && due.QuadPart < 0 &&
        SetWaitableTimer(azur_hidden_timer_, &due, 0, nullptr, nullptr, FALSE))
      WaitForSingleObject(azur_hidden_timer_, ms + 100); /* the limit only counts if the timer is lost */
    else
      Sleep(ms);
  }

  void AzurHiddenWait(int fps) {
    using clock = std::chrono::steady_clock;
    auto now = clock::now();
    if (now - azur_hidden_last_ > std::chrono::seconds(1)) { /* the first skipped present in a while */
      azur_hidden_since_ = now;
      azur_hidden_rate_ = 0;
    }
    int rate = now - azur_hidden_since_ < std::chrono::seconds(60) ? fps * 2 : fps;
    if (rate != azur_hidden_rate_) {
      azur_hidden_rate_ = rate;
      Logger::err(std::format("azur hidden-fps: window minimized, {} frames a second", rate));
    }
    auto interval = std::chrono::nanoseconds(1000000000ll / rate);
    auto due = azur_hidden_last_ + interval;
    if (now < due) {
      AzurHiddenSleep(due - now);
      now = clock::now();
      /* count from when the call was due, so the waits' overshoot does not lower the rate */
      azur_hidden_last_ = now - due < interval ? due : now;
    } else {
      azur_hidden_last_ = now;
    }
    if (now - azur_hidden_beat_ >= std::chrono::seconds(1)) {
      azur_hidden_beat_ = now;
      AzurHiddenBeat();
    }
  }

  void UpdateStatistics(const FrameStatisticsContainer& statistics, uint64_t frame_id) {
""")

patch(swapchain, "hidden-fps timer close",
      """    native_view_ = {};
    CloseHandle(present_semaphore_);
""",
      """    native_view_ = {};
    CloseHandle(present_semaphore_);
    if (azur_hidden_timer_) /* azur hidden-fps */
      CloseHandle(azur_hidden_timer_);
""")

patch(swapchain, "hidden-fps members",
      """  int preferred_max_frame_rate = 0;
  HUDState hud;
""",
      """  int preferred_max_frame_rate = 0;
  std::chrono::steady_clock::time_point azur_hidden_last_{}, azur_hidden_since_{}, azur_hidden_beat_{}; /* azur hidden-fps */
  int azur_hidden_rate_ = 0;
  HANDLE azur_hidden_timer_ = nullptr;
  HUDState hud;
""")

# ---------------------------------------------------------------- 12. init-guard
# None of these may change text inside what 10 put in (its "already applied" check looks for that text whole).
def macro_line(text):
    # one line of a multi-line macro as clang-format left it: the backslash in column 120
    return text.ljust(119) + "\\\n"


patch(init_hpp, "init-guard includes",
      '#include "dxmt_texture.hpp"\n',
      '#include "dxmt_texture.hpp"\n#include <deque> /* azur init-guard */\n#include <string>\n#include <utility>\n')

patch(init_hpp, "init-guard nop",
      """      ptr->next.set(nullptr);
      *p = (T *)ptr;
""",
      """      ptr->next.set(nullptr);
      if (init_guard_) /* azur init-guard: a command that is never filled in must not be encoded as it lies */
        ptr->type = WMTBlitCommandNop;
      *p = (T *)ptr;
""")

patch(init_hpp, "init-guard members",
      """  dxmt::mutex mutex_;

  void *cpu_command_heap;
""",
      """  dxmt::mutex mutex_;

  // azur init-guard: see runtime/patches/dxmt-apply.py (12) in azur-promilia-launcher. false = upstream behaviour
  bool init_guard_ = false;
  bool retry_pending_ = false; // an ALLOC_*/RETAIN macro sent what was pending and left its loop
  int retry_reason_ = 0;       // 0 command heap full, 1 zero buffer grew, 2 no upload block, 3 no zero buffer
  size_t retry_bytes_ = 0;     // what the allocation that failed had asked for (reasons 1 to 3)
  int retry_count_ = 0;        // passes made again for the initialization at hand
  uint64_t retry_total_[4] = {};
  uint64_t drop_total_ = 0;
  uint64_t wait_given_up_ = 0; // the batch that a wait for a staging block has timed out on
  uint64_t fail_total_ = 0;    // upload command buffers that ended with an error
  std::deque<std::pair<uint64_t, WMT::Reference<WMT::CommandBuffer>>> sent_uploads_;
  bool retryInit();
  void noUploadBlock(size_t size);
  void checkSentUploads(size_t keep);

  void *cpu_command_heap;
""")

patch("src/dxmt/dxmt_ring_bump_allocator.hpp", "init-guard retire block",
      """  Allocator allocator_;
};

class GpuPrivateBufferBlockAllocator {
""",
      """  Allocator allocator_;

public:
  // azur init-guard: see runtime/patches/dxmt-apply.py (12) in azur-promilia-launcher.
  // The newest block came without a buffer (Metal refused it). Left as it is, it is handed out until it
  // counts as full, and again every time the ring comes round to it. Marked like this it never fits again
  // and is freed as an ad-hoc block, so the next allocate() takes a finished block or asks Metal once more.
  void
  retire_newest_block() {
    std::lock_guard<mutex> lock(mutex_);
    if (!fifo.empty())
      fifo.back().allocated_size = fifo.back().total_size = 1;
  }
};

class GpuPrivateBufferBlockAllocator {
""")

patch(init_cpp, "init-guard block reason",
      macro_line("  if (!(buffer = allocateGpuHeap(size, buffer##_offset))) {") + macro_line("    flushInternal();"),
      macro_line("  if (!(buffer = allocateGpuHeap(size, buffer##_offset))) {")
      + macro_line("    noUploadBlock(size); /* azur init-guard */") + macro_line("    flushInternal();"))

patch(init_cpp, "init-guard macros",
      macro_line("    flushInternal();") + macro_line("    continue;"),
      macro_line("    flushInternal();") + macro_line("    retry_pending_ = true; /* azur init-guard */")
      + macro_line("    continue;"),
      count=5)

# every one of them (count 0): v0.80 has five of these loops and the development branch, on which
# dxmt-main-apply.py runs this file, a sixth (initDepthStencilWithData)
patch(init_cpp, "init-guard loops",
      "  } while (0);\n",
      "  } while (retryInit()); /* azur init-guard: was while (0), see dxmt-apply.py (12) */\n",
      count=0)

patch(init_cpp, "init-guard switch",
      """  upload_queue_event_ = device.newSharedEvent();
""",
      """  upload_queue_event_ = device.newSharedEvent();
  // azur init-guard: see runtime/patches/dxmt-apply.py (12) in azur-promilia-launcher.
  init_guard_ = env::getEnvVar("DXMT_INIT_GUARD") == "1";
""")

patch(init_cpp, "init-guard zero reason",
      """      flushInternal(); // keep a reference of old zero buffer
      zero_buffer_size_ = 0;
      return {};
""",
      """      flushInternal(); // keep a reference of old zero buffer
      zero_buffer_size_ = 0;
      retry_reason_ = 1, retry_bytes_ = size; /* azur init-guard */
      return {};
""")

patch(init_cpp, "init-guard no zero buffer fill",
      """    fill->type = WMTBlitCommandFillBuffer;
    fill->buffer = zero_buffer_;
""",
      """    fill->type = WMTBlitCommandFillBuffer;
    if (init_guard_ && !zero_buffer_) /* azur init-guard: Metal gave no buffer, so there is nothing to fill */
      fill->type = WMTBlitCommandNop;
    fill->buffer = zero_buffer_;
""")

patch(init_cpp, "init-guard no zero buffer",
      """    fill->value = 0;
  }
  return zero_buffer_;
""",
      """    fill->value = 0;
  }
  if (!zero_buffer_) { /* azur init-guard: Metal gave no buffer; the caller gives up, and the log says why */
    retry_reason_ = 3, retry_bytes_ = size;
    if (init_guard_)
      zero_buffer_size_ = 0; // ask Metal again next time (upstream: no zero fill up to this size from now on)
  }
  return zero_buffer_;
""")

patch(init_cpp, "init-guard functions",
      """std::uint64_t
ResourceInitializer::flushInternal() {
""",
      """// azur init-guard: see runtime/patches/dxmt-apply.py (12) in azur-promilia-launcher.
// The loops around the ALLOC_*/RETAIN macros end with this instead of "while (0)". A macro that could
// not allocate has sent what was pending and jumped here with `continue`; upstream then left the loop,
// and the initialization at hand was never queued. With DXMT_INIT_GUARD=1 the pass is made again, twice
// at most, now that the heaps are empty.
bool
ResourceInitializer::retryInit() {
  static const char *const reasons[] = {
      "command heap full", "zero buffer grew to", "no upload block of", "no zero buffer of"
  };
  if (!retry_pending_) {
    retry_count_ = 0;
    return false;
  }
  retry_pending_ = false;
  int reason = retry_reason_;
  size_t bytes = retry_bytes_;
  retry_reason_ = 0;
  retry_bytes_ = 0;
  if (!init_guard_)
    return false;
  bool again = retry_count_ < 2;
  retry_count_ = again ? retry_count_ + 1 : 0;
  auto n = again ? ++retry_total_[reason] : ++drop_total_;
  if ((n & (n - 1)) == 0) { // the 1st, 2nd, 4th, 8th ... time
    std::string what = reasons[reason];
    if (reason)
      what += " " + std::to_string((bytes + 1023) >> 10) + " KB";
    if (again)
      ERR("azur init-guard: initialization repeated after a forced flush (", what, ", ", n, " so far)");
    else
      ERR("azur init-guard: initialization dropped after two more passes (", what, ", ", n, " so far)");
  }
  if (again && reason == 2) {
    // Metal had no staging block to give. Everything sent so far (the macro's flush included) is waited
    // for, two seconds at most, so that the pass made again can take a block whose uploads have finished.
    // A batch that was not done in that time is not waited for again (no stall for every texture after it).
    uint64_t sent = current_seq_id_ - 1;
    if (upload_queue_event_.signaledValue() >= wait_given_up_) {
      upload_queue_event_.waitUntilSignaledValue(sent, 2000);
      if (upload_queue_event_.signaledValue() < sent) {
        wait_given_up_ = sent;
        ERR("azur init-guard: upload ", sent, " not finished after 2 s");
      }
    }
    cached_coherent_seq_id = upload_queue_event_.signaledValue();
  }
  return again;
}

// ALLOC_GPU got no buffer: the staging ring's newest block is one that Metal refused. Upstream leaves it in
// the ring, so every upload that lands in it is skipped, and again each time the ring comes round to it.
void
ResourceInitializer::noUploadBlock(size_t size) {
  retry_reason_ = 2;
  retry_bytes_ = size;
  if (init_guard_)
    gpu_command_heap_allocator.retire_newest_block();
}

// Upload command buffers that have been sent are kept until they finish, so that one that failed is named
// in the log (the 1st, 2nd, 4th, 8th ... of them). Upstream never looks at them again; only render command
// buffers get "Device error at frame". `keep` is how many that have not finished may stay: the oldest
// beyond that are waited for.
void
ResourceInitializer::checkSentUploads(size_t keep) {
  while (!sent_uploads_.empty()) {
    auto &sent = sent_uploads_.front();
    if (sent.second.status() < WMTCommandBufferStatusCompleted) {
      if (sent_uploads_.size() <= keep)
        break;
      sent.second.waitUntilCompleted();
    }
    if (sent.second.status() == WMTCommandBufferStatusError) {
      auto n = ++fail_total_;
      if ((n & (n - 1)) == 0) {
        auto pool = WMT::MakeAutoreleasePool();
        ERR("azur init-guard: upload ", sent.first, " failed (", n, " so far): ",
            sent.second.error().description().getUTF8String());
      }
    }
    sent_uploads_.pop_front();
  }
}

std::uint64_t
ResourceInitializer::flushInternal() {
""")

patch(init_cpp, "init-guard before send",
      """  auto seq_id = current_seq_id_++;
  auto cmdbuf = upload_queue_.commandBuffer();
""",
      """  auto seq_id = current_seq_id_++;
  // azur init-guard: the queue has kResourceInitializerChunks command buffers, and one that is still kept
  // in sent_uploads_ may count as taken. So at most one that has not finished is kept across this call;
  // with two, upstream waits here as well (inside commandBuffer()) until the older one is done.
  if (init_guard_)
    checkSentUploads(kResourceInitializerChunks - 1);
  auto cmdbuf = upload_queue_.commandBuffer();
""")

patch(init_cpp, "init-guard sent",
      """  cmdbuf.commit();
  reset();
""",
      """  cmdbuf.commit();
  if (init_guard_) /* azur init-guard */
    sent_uploads_.emplace_back(seq_id, cmdbuf);
  reset();
""")

patch(init_cpp, "init-guard idle check",
      """  if (idle()) {
    gpu_command_heap_allocator.free_blocks(cached_coherent_seq_id);
""",
      """  if (idle()) {
    if (init_guard_) /* azur init-guard: only looks, never waits */
      checkSentUploads(sent_uploads_.size());
    gpu_command_heap_allocator.free_blocks(cached_coherent_seq_id);
""")

print("all dxmt patches applied")
