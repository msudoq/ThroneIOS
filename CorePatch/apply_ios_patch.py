#!/usr/bin/env python3
"""Applies the minimal iOS NetworkExtension adaptation patch to throneproj/Throne/core/mobile."""

from pathlib import Path
import shutil
import sys


def replace_exact(path: Path, old: str, new: str, label: str) -> None:
    text = path.read_text(encoding="utf-8")
    if new in text:
        print(f"[patch] already applied: {label}")
        return
    if old not in text:
        raise RuntimeError(f"Expected snippet not found in {path} for {label}:\n{old}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
    print(f"[patch] applied: {label}")


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: apply_ios_patch.py <path-to-throne-repo>", file=sys.stderr)
        return 2

    patch_dir = Path(__file__).resolve().parent
    throne_dir = Path(sys.argv[1]).resolve()
    mobile_dir = throne_dir / "core" / "mobile"
    if not mobile_dir.is_dir():
        raise RuntimeError(f"Missing core/mobile directory: {mobile_dir}")

    # 1. Copy Darwin syscall bridge & iOS runtime memory/NE helpers.
    for filename in ("sys_darwin.go", "ios_runtime.go"):
        shutil.copy2(patch_dir / filename, mobile_dir / filename)
        print(f"[patch] copied: {filename}")

    # 2. Exclude darwin from sys_other.go so sys_darwin.go compiles cleanly.
    sys_other = mobile_dir / "sys_other.go"
    replace_exact(
        sys_other,
        "//go:build !linux",
        "//go:build !linux && !darwin",
        "sys_other.go build constraint",
    )

    # 3. Wire Apple NetworkExtension & Darwin platform flags in service.go.
    service_go = mobile_dir / "service.go"
    replace_exact(
        service_go,
        '\t"os"\n\t"sync"',
        '\t"os"\n\t"runtime"\n\t"sync"',
        "service.go runtime import",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) UsePlatformNetworkInterfaces() bool {\n\treturn true\n}",
        'func (w *platformInterfaceWrapper) UsePlatformNetworkInterfaces() bool {\n\treturn runtime.GOOS != "darwin"\n}',
        "service.go UsePlatformNetworkInterfaces",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) UnderNetworkExtension() bool {\n\treturn false\n}",
        "func (w *platformInterfaceWrapper) UnderNetworkExtension() bool {\n\treturn sUnderNetworkExtension.Load()\n}",
        "service.go UnderNetworkExtension",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) NetworkExtensionIncludeAllNetworks() bool {\n\treturn false\n}",
        "func (w *platformInterfaceWrapper) NetworkExtensionIncludeAllNetworks() bool {\n\treturn sIncludeAllNetworks.Load()\n}",
        "service.go NetworkExtensionIncludeAllNetworks",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) UsePlatformWIFIMonitor() bool {\n\treturn true\n}",
        'func (w *platformInterfaceWrapper) UsePlatformWIFIMonitor() bool {\n\treturn runtime.GOOS != "darwin"\n}',
        "service.go UsePlatformWIFIMonitor",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) UsePlatformConnectionOwnerFinder() bool {\n\treturn true\n}",
        'func (w *platformInterfaceWrapper) UsePlatformConnectionOwnerFinder() bool {\n\treturn runtime.GOOS != "darwin"\n}',
        "service.go UsePlatformConnectionOwnerFinder",
    )
    replace_exact(
        service_go,
        "func (w *platformInterfaceWrapper) UsePlatformNotification() bool {\n\treturn true\n}",
        'func (w *platformInterfaceWrapper) UsePlatformNotification() bool {\n\treturn runtime.GOOS != "darwin"\n}',
        "service.go UsePlatformNotification",
    )

    print("[patch] iOS core/mobile patch completed successfully.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
