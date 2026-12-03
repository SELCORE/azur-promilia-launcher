"""Our DXMT patches for the upstream development branch (main), used for the "DXMT 개발판" engine.

usage: python3 -I dxmt-main-apply.py <dxmt source dir (main)>

Runs runtime/patches/dxmt-apply.py (written for v0.80) on a main checkout and ports the hunks that
no longer match. On main:
  - the GPU hang fixes (1-3) and build fixes (4) are already upstream, so those hunks are skipped
    after checking that the upstream code is really there; our stricter marshal guards (2) are
    re-applied on top of upstream's;
  - auto-hdr (5): the function constant indices moved to a shared header, ours is defined beside it;
  - display-desc-cache (7): upstream now releases the ColorSync objects itself, only the cache is ours.
Any other hunk that fails to apply stops the build.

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


def sub(rel, name, old, new, count=1):
    text = read(rel)
    if new in text:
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
print("all dxmt patches applied to main (skipped as upstream/ported: %s)" % ", ".join(sorted(set(missed))))
