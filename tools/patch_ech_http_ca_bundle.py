#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""给 pub 缓存里的 ech_http 打补丁：把内嵌的 Mozilla 根证书拆段。

为什么需要
----------
ech_http 的 native 构建（src/CMakeLists.txt）会把 src/cacert.pem（约 200KB）
整段塞进一个 C++ raw string 字面量。MSVC 对**单个**字符串字面量有 16380 字节
上限，超了报：

    ca_bundle.h(257): error C2026: 字符串太长，已截断尾部字符

于是 Flutter Windows 构建在 `Target build_hooks failed` 处直接失败，
表现为 IDE 里 "Error: Build process failed. App failed to start"。
Linux / macOS / Android（clang）没有这个限制，所以只影响 Windows。

补丁做了什么
------------
把「整段塞进一个 raw string」改成「按行边界切成 ~12KB 多段，用 operator+
拼接」，每段都远小于上限，拼接结果与原 PEM 完全一致。

什么时候要重跑
--------------
pub 缓存被清理、`flutter pub cache repair`、换机器、或 ech_http 版本变化后，
补丁会丢。再次出现 C2026 / build_hooks failed 时，跑一次本脚本即可：

    python tools/patch_ech_http_ca_bundle.py

脚本是幂等的：已经是新写法就跳过，不会重复打。
如果上游以后自己修了（模板里不再有 @EH_CA_PEM@），脚本也会自动跳过。
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

OLD_CMAKE = '''file(READ "${CMAKE_CURRENT_SOURCE_DIR}/cacert.pem" EH_CA_PEM)
configure_file(ca_bundle.h.in "${CMAKE_CURRENT_BINARY_DIR}/ca_bundle.h" @ONLY)'''

NEW_CMAKE = '''file(READ "${CMAKE_CURRENT_SOURCE_DIR}/cacert.pem" EH_CA_PEM)
# MSVC 的单个字符串字面量上限是 16380 字节，超了报 C2026（字符串太长，已截断尾部字符）。
# Mozilla 根证书 ~200KB，原来整段塞进一个 raw string，在 Windows/MSVC 上必然编不过。
# 这里按「行边界」切成每段约 12KB，生成 std::string(R"(...)") + R"(...)" ... 的拼接，
# 每段都不碰上限；切点落在换行后面，UTF-8 多字节字符不会被打断。
string(LENGTH "${EH_CA_PEM}" EH_CA_LEN)
set(EH_CA_BODY "")
set(_eh_first TRUE)
set(_eh_pos 0)
while(_eh_pos LESS EH_CA_LEN)
  math(EXPR _eh_want "${_eh_pos} + 12000")
  if(_eh_want LESS EH_CA_LEN)
    string(SUBSTRING "${EH_CA_PEM}" ${_eh_pos} 12000 _eh_win)
    string(FIND "${_eh_win}" "\\n" _eh_nl REVERSE)
    if(_eh_nl GREATER 0)
      math(EXPR _eh_take "${_eh_nl} + 1")
    else()
      set(_eh_take 12000)
    endif()
  else()
    math(EXPR _eh_take "${EH_CA_LEN} - ${_eh_pos}")
  endif()
  string(SUBSTRING "${EH_CA_PEM}" ${_eh_pos} ${_eh_take} _eh_part)
  math(EXPR _eh_pos "${_eh_pos} + ${_eh_take}")
  if(_eh_first)
    string(APPEND EH_CA_BODY "      std::string(R\\"ECHCA(${_eh_part})ECHCA\\")\\n")
    set(_eh_first FALSE)
  else()
    string(APPEND EH_CA_BODY "      + R\\"ECHCA(${_eh_part})ECHCA\\")\\n")
  endif()
endwhile()
string(APPEND EH_CA_BODY "      ;\\n")
configure_file(ca_bundle.h.in "${CMAKE_CURRENT_BINARY_DIR}/ca_bundle.h" @ONLY)'''

NEW_TEMPLATE = '''#pragma once
#include <string>
inline const std::string &eh_ca_bundle() {
  // MSVC 单个字符串字面量上限 16380 字节（C2026），Mozilla 根证书 ~200KB，
  // 必须切成多段用 operator+ 拼接，不能塞进一个 raw string。
  static const std::string roots =
@EH_CA_BODY@  return roots;
}
'''


def cache_roots() -> list[Path]:
    roots: list[Path] = []
    env = os.environ.get("PUB_CACHE")
    if env:
        roots.append(Path(env) / "hosted")
    local = os.environ.get("LOCALAPPDATA")
    if local:
        roots.append(Path(local) / "Pub" / "Cache" / "hosted")
    roots.append(Path.home() / ".pub-cache" / "hosted")
    return roots


def patch_package(pkg: Path) -> str:
    cmake = pkg / "src" / "CMakeLists.txt"
    tpl = pkg / "src" / "ca_bundle.h.in"
    if not cmake.is_file() or not tpl.is_file():
        return "skip: 结构不符（不是预期的 ech_http 布局）"

    tpl_text = tpl.read_text(encoding="utf-8")
    if "@EH_CA_PEM@" not in tpl_text:
        return "skip: 已经是新写法，或上游已修"

    cmake_text = cmake.read_text(encoding="utf-8")
    if "ECHCA" in cmake_text:
        # CMake 已是新写法，只补模板
        tpl.write_text(NEW_TEMPLATE, encoding="utf-8", newline="")
        return "ok: 模板已更新"

    if OLD_CMAKE not in cmake_text:
        return "skip: CMakeLists 里找不到原始两行，版本可能变了，请手动确认"

    cmake.write_text(
        cmake_text.replace(OLD_CMAKE, NEW_CMAKE, 1), encoding="utf-8", newline=""
    )
    tpl.write_text(NEW_TEMPLATE, encoding="utf-8", newline="")
    return "ok: 已拆段"


def main() -> int:
    found = 0
    for root in cache_roots():
        if not root.is_dir():
            continue
        for host in sorted(root.iterdir()):
            if not host.is_dir():
                continue
            for pkg in sorted(host.glob("ech_http-*")):
                if not pkg.is_dir():
                    continue
                found += 1
                print(f"[{pkg}] {patch_package(pkg)}")
    if found == 0:
        print("没找到 ech_http 缓存，先跑一次 `flutter pub get`")
        return 1
    print("\n提醒：打完补丁要清掉旧的 native 构建缓存，让 CMake 重新生成 header：")
    print("  <项目>/windows/.dart_tool/hooks_runner/shared/ech_http/build/<hash>/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
