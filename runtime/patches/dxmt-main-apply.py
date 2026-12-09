"""Our DXMT patches for the upstream development branch (main), used for the "DXMT 개발판" engine.

usage: python3 -I dxmt-main-apply.py <dxmt source dir (main)>

Runs runtime/patches/dxmt-apply.py (written for v0.80) on a main checkout and ports the hunks that
no longer match. On main:
  - the GPU hang fixes (1-3) and build fixes (4) are already upstream, so those hunks are skipped
    after checking that the upstream code is really there; our stricter marshal guards (2) are
    re-applied on top of upstream's;
  - auto-hdr (5): the function constant indices moved to a shared header, ours is defined beside it;
  - display-desc-cache (7): upstream now releases the ColorSync objects itself, only the cache is ours;
  - hidden-fps (11) applies as it is (41cb137 with it built for 64 and 32 bit on 2026-12-07; not run). In
    src/d3d11/d3d11_swapchain.cpp it adds <algorithm>, which spike-trace (9, below) needs too and finds
    already there, and it puts its helpers right before UpdateStatistics, which is why spike-trace's
    block goes right after Present1 and not there.
Any other hunk that fails to apply stops the build.

Running it again on a patched tree is fine. A hunk is taken as applied while its whole new text is in the
file, so a hunk of this file must not put its lines inside the new text of a dxmt-apply.py hunk: two hunks
that insert before the same line do that, and the next run then adds both again (seen with 11 and 9 on
2026-12-07). After changing either file, run this one twice on a clean main checkout: the second run must
apply nothing and leave the tree as it was (diff -r).

Ours on main only:
9. spike-trace (src/dxmt/dxmt_statistics.hpp, dxmt_command_queue.cpp, src/d3d11/d3d11_swapchain.cpp,
   d3d11_context_impl.cpp, d3d11_shader.cpp, d3d11_pipeline*.cpp) - diagnostics, engine package -t1
   The launcher's frame recording of 2026-12-05 (M5 Pro, uncapped, 7 minutes) had 475 late frames (over twice
   the median and 20ms+, 69 a minute); 472 of them had a normal GPU time, so the time was lost on the CPU side:
   in the game's own threads, or on DXMT's encode thread waiting for a pipeline that is still being compiled
   (GetPipeline "may block"). Nothing in the logs told which. With DXMT_PACING_LOG=1 (set by the launcher
   while frame recording is on; nothing changes without it) every late frame gets an "azur spike" line in
   the DXMT log, with the local time to match the Metal HUD lines: the game's gap between Present calls, how
   long after its call the frame went out, how busy the encode thread was and how long it waited for
   pipelines, the frame before's encode and drawable times, the game thread's waits (present, commit, sync)
   and the shader and pipeline work done since the frame before. Every 60 frames an "azur trace" line sums
   that up with the encode thread's idle share and Metal's allocated memory (the second number of the
   metal-HUD lines is the same value). The counters are per command queue and per swapchain, because the game
   makes three D3D11 devices.
   Measured 2026-12-05 on the M5 Pro: a D3D11 test window (1800x1169 borderless, upscale x2 + HDR, the
   launcher's frame recording environment), 20 s runs, interleaved, trace on for -t1:
     CPU-bound (6000 small draws): 41cb137 415.4/421.0/423.2/415.5 fps, -t1 419.0/423.9/430.0/396.9 fps,
       Metal HUD frame interval median 2.28-2.32ms for both;
     GPU-bound (heavy pixel shader): 0.80 102.5/102.2/102.3 fps, -t1 102.4/102.4/102.3 fps, 9.78ms for both.
   No effect on FPS either way (inside the noise), and no spike was logged at a steady frame rate.
   With a new pixel shader every 20 frames the trace showed what it is for: the first new shader took
   34.7-38.7ms, 29-33ms of it the encode thread waiting for its pipeline (the Metal compiler starting up);
   later ones about 1ms of wait (conversion ~1.4ms, pipeline ~5ms); with warm caches no wait at all.
   The same run on 0.80 gave the same FPS (174.9 vs 174.8).

How the package azur-engine-overlay-dxmt-main-41cb137.tar.xz was built (2026-12-03, on the p9 runtime):
  git clone --depth 1 --branch main --recurse-submodules --shallow-submodules https://github.com/3Shain/dxmt.git src
      (main was at 41cb137d0457f50c416532d3f93d89717af961a8)
  python3 -I runtime/patches/dxmt-main-apply.py src
  export MACOSX_DEPLOYMENT_TARGET=14.0
  meson setup --cross-file build-win64.txt -Dnative_llvm_path=<LLVM 15.0.7 x86_64, see build-runtime.sh dxmt> \
      -Dwine_install_path=<unpacked p9 runtime>/wine -Denable_nvapi=true -Denable_nvngx=true \
      build64 --buildtype release --prefix <out64> --strip && ninja -C build64 && meson install -C build64
  meson setup --cross-file build-win32.txt (same options without the two enable_ ones) build32 ... --prefix <out32>
  The overlay holds, under wine/: lib/wine/x86_64-windows/{d3d10core,d3d11,dxgi,winemetal,nvapi64,nvngx}.dll,
  lib/wine/x86_64-unix/winemetal.so, lib/wine/i386-windows/{d3d10core,d3d11,dxgi,winemetal}.dll and SOURCES.txt
  (the base runtime's, with the DXMT paragraph rewritten). The 32-bit DLLs are rebuilt too because they share
  winemetal.so with the 64-bit ones.
The package azur-engine-overlay-dxmt-main-41cb137-t1.tar.xz (2026-12-05, p9 runtime, 11479916 bytes, sha256
f1932911263ee4d1d0c31843a143c12af74bc0e167b5634f7e627e87c3889469): the same source, steps and files, with this
file at that date (spike-trace added); SOURCES.txt also says the late-frame trace is in. Its Wine SDK
(-Dwine_install_path) was a p12 test-engine runtime, not p9: the import libraries and winebuild are the same,
and winemetal.so links ntdll.so and winemac.so by name; the package was run on a copy of the p9 runtime.
The tar holds files only, sorted, owner 0:0, no macOS metadata, xz -9e. The package is tied to the runtime it
was built on (ENGINE_BASE must equal RUNTIME_NAME): when the default runtime changes, rebuild it against the new one.
The package azur-engine-overlay-dxmt-main-41cb137-p13.tar.xz (2026-12-05, p13 runtime, 11484120 bytes, sha256
6747d91d2c8ffadd52c076e951949a54e0b46c44f122e201a92c0798a8ae414d, ENGINE_DXMT_REV dxmt-main-41cb137-p13): the
same 41cb137 source with this file and dxmt-apply.py as of p13 (its 9 log-flush and 10 staging-cap apply to main
unchanged), against the p13 runtime as the Wine SDK (checked file by file against its tar.xz). SOURCES.txt is the
p13 runtime's with the DXMT paragraph rewritten; the same 12 files. On copies of p13, the engine switch default ->
DXMT dev -> default (without starting Wine) gives back p13's files exactly, and a windowless D3D11 test (device,
96 MB of textures with initial data read back, a clear) passed on 64 and 32 bit, with and without
DXMT_STAGING_CAP_MB=16.
The package azur-engine-overlay-dxmt-main-41cb137-p15.tar.xz (2026-12-09, p13r2 runtime, 11496008 bytes, sha256
fd14dd0cce5f27d6d25d0469a39305a88fa7f07a0dfab9afb852e285428ef88e, ENGINE_DXMT_REV dxmt-main-41cb137-p15): a clean
41cb137 with this file and dxmt-apply.py as of p15 (so 11 hidden-fps and 12 init-guard are in, off unless their
variables are set), against the p13r2 runtime as the Wine SDK. A second run of this file changed nothing. Same 12
files; SOURCES.txt is p13r2's with the DXMT paragraph rewritten. Packed after runtime/scrub-home.py --sign, numeric
owners, no metadata, xz -9e. On a copy of p13r2 (AZUR_HOME): default -> DXMT dev -> default gives back p13r2's
3,695 files exactly, and the windowless probe (96 textures with initial data read back, a clear) passed on 64 and
32 bit, with no variable, DXMT_INIT_GUARD=1, and DXMT_INIT_GUARD=1 DXMT_STAGING_CAP_MB=16. Not run in the game.
"""
import os
import sys

src = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
base = os.path.join(here, "dxmt-apply.py")

UPSTREAM = {"gs/ts-marshal-loop", "ts-marshal-guard", "gs-marshal-guard", "skip-empty-draw",
            "skip-empty-draw-indexed", "skip-empty-draw-instanced", "skip-empty-draw-indexed-instanced"}
PORTED = {"auto-hdr fc index", "display-desc-cache release tag", "display-desc-cache"}

code = open(base, encoding="utf-8").read()
old_raise = "        raise SystemExit(f\"{rel}: patch '{name}' expected {count or 'some'} match(es), found {n}\")"
if code.count(old_raise) != 1:
    raise SystemExit("dxmt-apply.py changed: its patch() no longer looks as expected")
code = code.replace(old_raise, "        _missed(rel, name, count, n); return")
missed = []


def _missed(rel, name, count, n):
    if name not in UPSTREAM | PORTED:
        raise SystemExit(f"{rel}: patch '{name}' expected {count or 'some'} match(es), found {n} (not known to differ on main)")
    missed.append(name)
    print(f"{rel}: {name} skipped ({'upstream has it' if name in UPSTREAM else 'ported below'})")


exec(compile(code, base, "exec"), {"__name__": "__main__", "_missed": _missed, "__file__": base})


def read(rel):
    return open(os.path.join(src, rel), encoding="utf-8").read()


def sub(rel, name, old, new, count=1, done=None):
    # done: the part of `new` that shows the hunk is in, when a dxmt-apply.py hunk may have put it there
    text = read(rel)
    if (done or new) in text:
        print(f"{rel}: {name} already applied")
        return
    n = text.count(old)
    if n != count:
        raise SystemExit(f"{rel}: port '{name}' expected {count} match(es), found {n}")
    open(os.path.join(src, rel), "w", encoding="utf-8").write(text.replace(old, new))
    print(f"{rel}: applied {name} ({n}x)")


def need(rel, name, text, count=1):
    n = read(rel).count(text)
    if n < count:
        raise SystemExit(f"{rel}: upstream fix '{name}' not found ({n} of {count}); main changed, check the hang fixes")
    print(f"{rel}: upstream has {name}")


# 1-3. the hang fixes must be in the tree in upstream's own form
metal = "src/dxmt/dxmt_command.metal"
ctx = "src/d3d11/d3d11_context_impl.cpp"
need(metal, "marshal loop advance", "    index++;\n", 2)
need(ctx, "skip empty Draw", "    if (unlikely(!VertexCount))\n")
need(ctx, "skip empty DrawIndexed", "    if (unlikely(!IndexCount))\n")
need(ctx, "skip empty DrawInstanced", "    if (unlikely(!VertexCountPerInstance || !InstanceCount))\n")
need(ctx, "skip empty DrawIndexedInstanced", "    if (unlikely(!IndexCountPerInstance || !InstanceCount))\n")

# 2. marshal guards: upstream zeroes empty draws, but `patch_count - 1` still underflows when a draw has
# fewer vertices than one patch, a zero divisor still divides, and `x * instances` is still compared
# in 32 bits. Keep our stricter form (3Shain/dxmt#200): any of those means nothing to dispatch.
sub(metal, "ts-marshal-guard (main)",
    "    uint patch_count_per_instance = task.draw_arguments.x / (uint)task.control_point_count;\n"
    "    uint x = (patch_count_per_instance - 1) / task.patch_per_group + 1;\n"
    "    if ((task.draw_arguments.x * task.draw_arguments.y) == 0 ||\n"
    "        x * task.draw_arguments.y > task.max_object_threadgroups) {\n",
    "    /* azur: 3Shain/dxmt#200 on top of upstream's guard */\n"
    "    uint patch_count_per_instance = task.control_point_count\n"
    "        ? task.draw_arguments.x / (uint)task.control_point_count : 0;\n"
    "    uint x = (patch_count_per_instance && task.patch_per_group)\n"
    "        ? (patch_count_per_instance - 1) / task.patch_per_group + 1 : 0;\n"
    "    if (!x || !task.draw_arguments.y ||\n"
    "        (ulong)x * (ulong)task.draw_arguments.y > task.max_object_threadgroups) {\n")
sub(metal, "gs-marshal-guard (main)",
    "    uint x = (task.draw_arguments.x - 1) / task.vertex_count_per_warp + 1;\n"
    "    if ((task.draw_arguments.x * task.draw_arguments.y) == 0 ||\n"
    "        x * task.draw_arguments.y > task.max_object_threadgroups) {\n",
    "    /* azur: 3Shain/dxmt#200 on top of upstream's guard */\n"
    "    uint x = (task.draw_arguments.x && task.vertex_count_per_warp)\n"
    "        ? (task.draw_arguments.x - 1) / task.vertex_count_per_warp + 1 : 0;\n"
    "    if (!x || !task.draw_arguments.y ||\n"
    "        (ulong)x * (ulong)task.draw_arguments.y > task.max_object_threadgroups) {\n")

# 5. auto-hdr: the present function constant indices moved out of dxmt_presenter.cpp into a header the
# Metal shader includes too. The shader hunk defines ours for the shader; define the same value for C++.
sub("src/dxmt/dxmt_presenter.cpp", "auto-hdr fc index (main)",
    "namespace dxmt {\n",
    "namespace dxmt {\n\nconstexpr uint32_t kPresentFCIndex_AutoHDR = 0x106; /* azur auto-hdr, same as dxmt_command.metal */\n")

# 7. display-desc-cache: keep upstream's releases, put the cache in front of the ColorSync calls
unix = "src/winemetal/unix/winemetal_unix.c"
sub(unix, "display-desc-cache (main)",
    "  struct WMTDisplayDescription *desc_out = params->arg.ptr;\n"
    "  ColorSyncProfileRef profile = ColorSyncProfileCreateWithDisplayID(display_id);\n"
    "  ColorSyncProfileRef fallback = NULL;\n"
    "  if (!profile || !GetDisplayColorGamut(profile, desc_out)) {\n"
    "    fallback = ColorSyncProfileCreateWithName(kColorSyncGenericRGBProfile);\n"
    "    if (fallback)\n"
    "      GetDisplayColorGamut(fallback, desc_out);\n"
    "  }\n",
    "  struct WMTDisplayDescription *desc_out = params->arg.ptr;\n"
    "  azur_get_display_gamut(display_id, desc_out); /* azur display-desc-cache */\n")
sub(unix, "display-desc-cache (main) releases",
    "  }\n  }\n"
    "  if (profile)\n    CFRelease(profile);\n"
    "  if (fallback)\n    CFRelease(fallback);\n"
    "  return STATUS_SUCCESS;\n",
    "  }\n  }\n"
    "  return STATUS_SUCCESS;\n")

# 9. spike-trace (DXMT_PACING_LOG=1 only): where the time of a late frame went
stats = "src/dxmt/dxmt_statistics.hpp"
sub(stats, "spike-trace includes",
    "#include <array>\n#include <chrono>\n",
    "#include <array>\n#include <atomic>\n#include <chrono>\n#include <cstdint>\n#include <cstdlib>\n")
sub(stats, "spike-trace counters",
    "using clock = std::chrono::high_resolution_clock;\n",
    """using clock = std::chrono::high_resolution_clock;

/* azur spike-trace: see runtime/patches/dxmt-main-apply.py in azur-promilia-launcher (9).
 * With DXMT_PACING_LOG=1 these count the process's shader and pipeline work for the "azur spike" and
 * "azur trace" log lines (each command queue times its own encode thread). Otherwise nothing is counted. */
inline bool
azur_trace_enabled() {
  static const bool enabled = [] {
    const char *v = getenv("DXMT_PACING_LOG");
    return v && *v && *v != '0';
  }();
  return enabled;
}

struct AzurTraceCounters {
  std::atomic<uint32_t> shader_objects{0};   /* new shaders the game created (DXBC parsed on its thread) */
  std::atomic<uint64_t> shader_object_ns{0};
  std::atomic<uint32_t> shader_hits{0};      /* shader variants loaded from DXMT's shader cache */
  std::atomic<uint64_t> shader_hit_ns{0};
  std::atomic<uint32_t> shader_misses{0};    /* shader variants converted from DXBC (not in the cache yet) */
  std::atomic<uint64_t> shader_miss_ns{0};
  std::atomic<uint32_t> psos{0};             /* Metal pipeline states made (compiled unless Metal's cache has them) */
  std::atomic<uint64_t> pso_ns{0};
};

inline AzurTraceCounters &
azur_trace() {
  static AzurTraceCounters counters;
  return counters;
}

/* adds the time between construction and destruction to a count/time pair while the trace is on */
class AzurTraceTimer {
  std::atomic<uint32_t> *count_ = nullptr;
  std::atomic<uint64_t> *ns_ = nullptr;
  clock::time_point t0_{};

public:
  AzurTraceTimer(std::atomic<uint32_t> &count, std::atomic<uint64_t> &ns) {
    if (azur_trace_enabled()) {
      count_ = &count;
      ns_ = &ns;
      t0_ = clock::now();
    }
  }
  AzurTraceTimer(const AzurTraceTimer &) = delete;
  AzurTraceTimer &operator=(const AzurTraceTimer &) = delete;
  void
  retarget(std::atomic<uint32_t> &count, std::atomic<uint64_t> &ns) {
    if (count_) {
      count_ = &count;
      ns_ = &ns;
    }
  }
  ~AzurTraceTimer() {
    if (count_) {
      count_->fetch_add(1, std::memory_order_relaxed);
      ns_->fetch_add(std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now() - t0_).count(),
                     std::memory_order_relaxed);
    }
  }
};
""")
sub(stats, "spike-trace frame fields",
    "  ScalerInfo last_scaler_info{};\n\n  void\n  reset() {\n",
    "  ScalerInfo last_scaler_info{};\n"
    "  clock::duration azur_pso_wait{};       /* azur spike-trace (9): encode thread waiting for pipelines */\n"
    "  uint32_t azur_pso_waits = 0;\n"
    "  clock::time_point azur_present_call{}; /* azur spike-trace (9): when the game called Present */\n"
    "\n  void\n  reset() {\n")
sub(stats, "spike-trace frame reset",
    "    last_scaler_info.type = {};\n",
    "    last_scaler_info.type = {};\n"
    "    azur_pso_wait = {}; /* azur spike-trace (9) */\n"
    "    azur_pso_waits = 0;\n"
    "    azur_present_call = {};\n")

# (per queue: the game had three D3D11 devices, each with its own encode thread, in the 2026-12-04 hang report)
sub("src/dxmt/dxmt_command_queue.hpp", "spike-trace encode idle counter",
    "  FrameStatisticsContainer statistics;\n",
    "  FrameStatisticsContainer statistics;\n"
    "  std::atomic<uint64_t> azur_encode_idle_ns{0}; /* azur spike-trace (9): this queue's encode thread waiting */\n")
sub("src/dxmt/dxmt_command_queue.cpp", "spike-trace encode idle",
    "    ready_for_encode.wait(internal_seq, std::memory_order_acquire);\n",
    """    if (azur_trace_enabled()) { /* azur spike-trace: see runtime/patches/dxmt-main-apply.py (9) */
      auto azur_t0 = clock::now();
      ready_for_encode.wait(internal_seq, std::memory_order_acquire);
      azur_encode_idle_ns.fetch_add(
          std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now() - azur_t0).count(),
          std::memory_order_relaxed);
    } else {
      ready_for_encode.wait(internal_seq, std::memory_order_acquire);
    }
""")

trace_include = '#include "Metal.hpp"\n#include "dxmt_statistics.hpp" /* azur spike-trace (9) */\n'
for rel in ("src/d3d11/d3d11_shader.cpp", "src/d3d11/d3d11_pipeline.cpp",
            "src/d3d11/d3d11_pipeline_gs.cpp", "src/d3d11/d3d11_pipeline_ts.cpp"):
    sub(rel, "spike-trace include", '#include "Metal.hpp"\n', trace_include)
sub("src/d3d11/d3d11_pipeline_cache.cpp", "spike-trace include",
    '#include "dxmt_shader_cache.hpp"\n',
    '#include "dxmt_shader_cache.hpp"\n#include "dxmt_statistics.hpp" /* azur spike-trace (9) */\n')

sub("src/d3d11/d3d11_pipeline_cache.cpp", "spike-trace shader objects",
    "    MTL_SHADER_REFLECTION reflection;\n"
    "    if (SM50Initialize(pBytecode, BytecodeLength, &sm50, &reflection, &err)) {\n",
    "    MTL_SHADER_REFLECTION reflection;\n"
    "    AzurTraceTimer azur_timer(azur_trace().shader_objects, azur_trace().shader_object_ns); /* azur spike-trace (9) */\n"
    "    if (SM50Initialize(pBytecode, BytecodeLength, &sm50, &reflection, &err)) {\n")

sub("src/d3d11/d3d11_shader.cpp", "spike-trace shader variants",
    "    WMT::Reference<WMT::Error> err;\n"
    "    WMT::Reference<WMT::DispatchData> lib_data = shader_->find_cached_variant(variant_digest_);\n",
    "    WMT::Reference<WMT::Error> err;\n"
    "    /* azur spike-trace: see runtime/patches/dxmt-main-apply.py (9); counted as a miss once it compiles */\n"
    "    AzurTraceTimer azur_timer(azur_trace().shader_hits, azur_trace().shader_hit_ns);\n"
    "    WMT::Reference<WMT::DispatchData> lib_data = shader_->find_cached_variant(variant_digest_);\n")
sub("src/d3d11/d3d11_shader.cpp", "spike-trace shader misses",
    "    if (!lib_data) {\n      SM50_COMPILED_BITCODE bitcode;\n",
    "    if (!lib_data) {\n"
    "      azur_timer.retarget(azur_trace().shader_misses, azur_trace().shader_miss_ns); /* azur spike-trace (9) */\n"
    "      SM50_COMPILED_BITCODE bitcode;\n")

pso_timer = "AzurTraceTimer azur_timer(azur_trace().psos, azur_trace().pso_ns); /* azur spike-trace (9) */"
sub("src/d3d11/d3d11_pipeline.cpp", "spike-trace render pso",
    "    state_ = device_->GetMTLDevice().newRenderPipelineState(info, err);\n",
    "    {\n      " + pso_timer + "\n      state_ = device_->GetMTLDevice().newRenderPipelineState(info, err);\n    }\n")
sub("src/d3d11/d3d11_pipeline.cpp", "spike-trace compute pso",
    "    state_ = device_->GetMTLDevice().newComputePipelineState(info, err);\n",
    "    {\n      " + pso_timer + "\n      state_ = device_->GetMTLDevice().newComputePipelineState(info, err);\n    }\n")
sub("src/d3d11/d3d11_pipeline_gs.cpp", "spike-trace gs pso",
    "    state_mesh_ = device_->GetMTLDevice().newRenderPipelineState(info, err);\n",
    "    {\n      " + pso_timer + "\n      state_mesh_ = device_->GetMTLDevice().newRenderPipelineState(info, err);\n    }\n")
sub("src/d3d11/d3d11_pipeline_ts.cpp", "spike-trace ts pso",
    "      std::lock_guard<dxmt::mutex> lock(ts_global_mutex);\n      state_rasterization_ =\n",
    "      std::lock_guard<dxmt::mutex> lock(ts_global_mutex);\n      " + pso_timer + "\n      state_rasterization_ =\n")

sub(ctx, "spike-trace pipeline wait helper",
    '#include "util_win32_compat.h"\n\nnamespace dxmt {\n',
    """#include "util_win32_compat.h"

namespace dxmt {

/* azur spike-trace: see runtime/patches/dxmt-main-apply.py in azur-promilia-launcher (9).
 * With DXMT_PACING_LOG=1, the encode thread's waits for pipelines that are still being compiled are added
 * to the frame's statistics. Otherwise this is the plain GetPipeline call. */
template <typename Pipeline, typename Compiled>
static inline void
azur_get_pipeline(ArgumentEncodingContext &enc, const Pipeline &pso, Compiled *out) {
  if (azur_trace_enabled() && !pso->GetIsDone()) {
    auto t0 = clock::now();
    pso->GetPipeline(out);
    auto &stats = enc.currentFrameStatistics();
    stats.azur_pso_wait += clock::now() - t0;
    stats.azur_pso_waits++;
    return;
  }
  pso->GetPipeline(out);
}
""")
sub(ctx, "spike-trace graphics pipeline waits",
    "      pso->GetPipeline(&GraphicsPipeline); // may block\n",
    "      azur_get_pipeline(enc, pso, &GraphicsPipeline); // may block (azur spike-trace times it)\n", 3)
sub(ctx, "spike-trace compute pipeline wait",
    "      pso->GetPipeline(&ComputePipeline); // may block\n",
    "      azur_get_pipeline(enc, pso, &ComputePipeline); // may block (azur spike-trace times it)\n")

swapchain = "src/d3d11/d3d11_swapchain.cpp"
# (<algorithm> for AzurSpikeTrace. dxmt-apply.py's 11 rewrites the same include lines first and adds it too
# ("hidden-fps includes"), so with 11 there is nothing left to do here; without 11 this hunk adds it.)
sub(swapchain, "spike-trace include",
    "#include <atomic>\n#include <cfloat>\n#include <format>\n",
    "#include <algorithm>\n#include <atomic>\n#include <cfloat>\n#include <format>\n",
    done="#include <algorithm>\n")
sub(swapchain, "spike-trace present call",
    "    std::unique_lock<d3d11_device_mutex> lock(device_->mutex);\n\n    device_context_->PrepareFlush();\n",
    "    /* azur spike-trace (9): when the game called Present, for the \"azur spike\" lines */\n"
    "    auto azur_present_call = azur_trace_enabled() ? clock::now() : clock::time_point{};\n"
    "    std::unique_lock<d3d11_device_mutex> lock(device_->mutex);\n\n    device_context_->PrepareFlush();\n")
sub(swapchain, "spike-trace present call stored",
    "    auto chunk = cmd_queue.CurrentChunk();\n"
    "    chunk->signal_frame_latency_fence_ = cmd_queue.CurrentFrameSeq();\n",
    "    auto chunk = cmd_queue.CurrentChunk();\n"
    "    chunk->signal_frame_latency_fence_ = cmd_queue.CurrentFrameSeq();\n"
    "    if (azur_trace_enabled()) /* azur spike-trace (9) */\n"
    "      cmd_queue.CurrentFrameStatistics().azur_present_call = azur_present_call;\n")
# (called beside UpdateStatistics, not inside it, so dxmt-apply.py's "azur hud line" stays as it wrote it)
sub(swapchain, "spike-trace call",
    "        this->UpdateStatistics(ctx.queue().statistics, ctx.currentFrameId());\n",
    "        this->UpdateStatistics(ctx.queue().statistics, ctx.currentFrameId());\n"
    "        if (azur_trace_enabled()) /* azur spike-trace (9) */\n"
    "          this->AzurSpikeTrace(ctx.queue(), ctx.currentFrameId());\n", 2)
# (right after Present1, not right before UpdateStatistics: dxmt-apply.py's 11 inserts its helpers before that
# line ("hidden-fps helpers"), and with this block between the two both hunks went in again on the next run.
# A tree patched before 11 has the block in this same place.)
present1_end = "    cmd_queue.PresentBoundary();\n\n    return hr;\n  };\n"
sub(swapchain, "spike-trace lines",
    present1_end,
    present1_end + """
  /* azur spike-trace: see runtime/patches/dxmt-main-apply.py in azur-promilia-launcher (9).
   * Runs on the encode thread for every presented frame when DXMT_PACING_LOG=1. A frame that took more
   * than twice the median of the last 128 and at least 20ms gets an "azur spike" line (local time, so it
   * can be matched with the Metal HUD log) saying where the time went; every 60 frames an "azur trace"
   * line sums up shader and pipeline work, the encode thread's idle share and Metal's allocated memory. */
  struct AzurSpikeSnapshot {
    uint64_t idle_ns = 0, object_ns = 0, hit_ns = 0, miss_ns = 0, pso_ns = 0;
    uint32_t objects = 0, hits = 0, misses = 0, psos = 0;
  };
  struct AzurSpikeState { /* this swapchain's, only touched on its device's encode thread */
    clock::time_point last_present{}, last_call{}, window_start{}, line_start{};
    AzurSpikeSnapshot last_frame, last_line;
    float intervals[128] = {};
    uint64_t intervals_seen = 0;
    uint32_t window_lines = 0, skipped = 0, line_spikes = 0, line_pso_waits = 0;
    clock::duration line_pso_wait{};
  } azur_spike_;

  void AzurSpikeTrace(CommandQueue &queue, uint64_t frame_id) {
    using Snapshot = AzurSpikeSnapshot;
    const FrameStatisticsContainer &statistics = queue.statistics;
    auto &[last_present, last_call, window_start, line_start, last_frame, last_line, intervals, intervals_seen,
           window_lines, skipped, line_spikes, line_pso_waits, line_pso_wait] = azur_spike_;
    auto ms = [](clock::duration d) { return std::chrono::duration<double, std::milli>(d).count(); };
    auto ns_ms = [](uint64_t ns) { return ns / 1000000.0; };
    auto set = [](clock::time_point t) { return t.time_since_epoch().count() != 0; };
    auto &counters = azur_trace();
    Snapshot snap;
    snap.idle_ns = queue.azur_encode_idle_ns.load(std::memory_order_relaxed);
    snap.object_ns = counters.shader_object_ns.load(std::memory_order_relaxed);
    snap.hit_ns = counters.shader_hit_ns.load(std::memory_order_relaxed);
    snap.miss_ns = counters.shader_miss_ns.load(std::memory_order_relaxed);
    snap.pso_ns = counters.pso_ns.load(std::memory_order_relaxed);
    snap.objects = counters.shader_objects.load(std::memory_order_relaxed);
    snap.hits = counters.shader_hits.load(std::memory_order_relaxed);
    snap.misses = counters.shader_misses.load(std::memory_order_relaxed);
    snap.psos = counters.psos.load(std::memory_order_relaxed);
    auto work = [&](const Snapshot &since) {
      return std::format("game made {} shaders ({:.1f}ms) | variants converted {} ({:.1f}ms) cached {} ({:.1f}ms) | "
                         "pipelines {} ({:.1f}ms)",
                         snap.objects - since.objects, ns_ms(snap.object_ns - since.object_ns),
                         snap.misses - since.misses, ns_ms(snap.miss_ns - since.miss_ns),
                         snap.hits - since.hits, ns_ms(snap.hit_ns - since.hit_ns),
                         snap.psos - since.psos, ns_ms(snap.pso_ns - since.pso_ns));
    };
    auto now = clock::now();
    auto &cur = statistics.at(frame_id);      /* this frame: pipeline waits, game-side waits */
    auto &prev = statistics.at(frame_id - 1); /* the frame before: its encode and drawable times are complete */
    line_pso_wait += cur.azur_pso_wait;
    line_pso_waits += cur.azur_pso_waits;
    if (set(last_present)) {
      double took = ms(now - last_present);
      float median = 0;
      size_t n = (size_t)std::min<uint64_t>(intervals_seen, 128);
      if (n >= 16) {
        float sorted[128];
        std::copy(intervals, intervals + n, sorted);
        std::nth_element(sorted, sorted + n / 2, sorted + n);
        median = sorted[n / 2];
      }
      intervals[intervals_seen++ % 128] = (float)took;
      if (median > 0 && took >= 20.0 && took > 2.0 * median) {
        line_spikes++;
        if (now - window_start >= std::chrono::seconds(1)) {
          window_start = now;
          window_lines = 0;
        }
        if (window_lines >= 20) {
          skipped++;
        } else {
          window_lines++;
          SYSTEMTIME st;
          GetLocalTime(&st);
          auto call = cur.azur_present_call;
          double idle = ns_ms(snap.idle_ns - last_frame.idle_ns);
          Logger::err(std::format(
              "azur spike: {:02}:{:02}:{:02}.{:03} frame {} took {:.1f}ms (median {:.1f}) | game present gap {:.1f}ms, "
              "presented {:.1f}ms after the call | encode thread busy {:.1f}ms, pipeline wait {:.1f}ms x{}, frame before "
              "encode {:.1f}+{:.1f}ms drawable wait {:.1f}ms | game waits: present {:.1f}ms commit {:.1f}ms sync {} "
              "{:.1f}ms | {}{}",
              st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, frame_id, took, median,
              set(call) && set(last_call) ? ms(call - last_call) : -1.0, set(call) ? ms(now - call) : -1.0,
              std::max(took - idle, 0.0), ms(cur.azur_pso_wait), cur.azur_pso_waits,
              ms(prev.encode_prepare_interval), ms(prev.encode_flush_interval), ms(prev.drawable_blocking_interval),
              ms(cur.present_latency_interval), ms(cur.commit_interval), cur.sync_count, ms(cur.sync_interval),
              work(last_frame), skipped ? std::format(" | {} more not logged", skipped) : std::string()));
          skipped = 0;
        }
      }
    }
    last_present = now;
    last_call = cur.azur_present_call;
    last_frame = snap;
    if (frame_id % 60 == 0) {
      if (set(line_start)) {
        double span = ms(now - line_start);
        Logger::err(std::format(
            "azur trace: frame {} spikes {} | pipeline wait {:.1f}ms x{} | {} | encode thread idle {:.0f}% | "
            "metal allocated {}MB",
            frame_id, line_spikes, ms(line_pso_wait), line_pso_waits, work(last_line),
            span > 0 ? 100.0 * ns_ms(snap.idle_ns - last_line.idle_ns) / span : 0.0,
            device_->GetMTLDevice().currentAllocatedSize() >> 20));
      }
      line_start = now;
      last_line = snap;
      line_pso_wait = {};
      line_pso_waits = 0;
      line_spikes = 0;
    }
  }
""")
print("all dxmt patches applied to main (skipped as upstream/ported: %s)" % ", ".join(sorted(set(missed))))
