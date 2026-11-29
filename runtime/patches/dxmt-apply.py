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

print("all dxmt patches applied")
