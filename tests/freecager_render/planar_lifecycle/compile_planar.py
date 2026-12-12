#!/usr/bin/env python3
"""Build standalone SPIR-V for actual embedded stage sources (Debian: libshaderc1).
Optional positional output directory also writes the SPIR-V and GLSL for offline validation.
This never substitutes for an in-frame GPU test.
"""
import argparse
import ast
import ctypes
import ctypes.util
import os
from pathlib import Path
import re

def shader_constants():
    default_shader = Path(__file__).resolve().parents[3] / "modules/cage_rt_preview/planar/shaders.gd"
    src = Path(os.environ.get("CAGE_SHADER_FILE", default_shader)).read_text()
    src = re.sub(r"^extends RefCounted\s*", "", src)
    src = re.sub(r"^const (\w+)\s*:=\s*", r"\1 = ", src, flags=re.M)
    found = {}
    def string(node):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return node.value
        if isinstance(node, ast.Name):
            return found[node.id]
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
            return string(node.left) + string(node.right)
        raise ValueError(f"Unrecognized GLSL constant expression: {ast.dump(node)}")
    for n in ast.parse(src).body:
        if not isinstance(n, ast.Assign) or len(n.targets)!=1 or not isinstance(n.targets[0],ast.Name):
            raise ValueError("Unexpected source declaration")
        found[n.targets[0].id]=string(n.value)
    return found

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", nargs="?", type=Path)
    opt = parser.parse_args()
    if opt.out:
        opt.out.mkdir(exist_ok=True,parents=True)
    lib=ctypes.CDLL(ctypes.util.find_library("shaderc") or "libshaderc.so.1")
    p, integer, size, text = ctypes.c_void_p, ctypes.c_int, ctypes.c_size_t, ctypes.c_char_p
    def fn(name, ret, *args):
        fun = getattr(lib,"shaderc_"+name)
        fun.argtypes = list(args); fun.restype = ret
        return fun
    compiler = fn("compiler_initialize",p)()
    options = fn("compile_options_initialize",p)()
    if not compiler or not options: raise RuntimeError("Cannot create shaderc compiler")
    try:
        # Vulkan 1.2 validation target; the fallback does not require ray-tracing extensions.
        fn("compile_options_set_target_env",None,p,integer,ctypes.c_uint32)(options,0,(1<<22)|(2<<12))
        compile_stage = fn("compile_into_spv",p,p,text,size,integer,text,text,p)
        shaders = shader_constants()
        for name,kind in [("CLASSIFY",2),("COMPOSE",2),("RAYGEN",14),("ANY_HIT",15),("HIT",16),("MISS",17)]:
            src = shaders[name].encode()
            result = compile_stage(compiler,src,len(src),kind,name.encode(),b"main",options)
            if not result: raise RuntimeError(f"No result: {name}")
            try:
                status = fn("result_get_compilation_status",integer,p)(result)
                if status:
                    raise RuntimeError(fn("result_get_error_message",text,p)(result).decode())
                n = fn("result_get_length",size,p)(result)
                if opt.out:
                    binary = ctypes.string_at(fn("result_get_bytes",p,p)(result),n)
                    (opt.out / (name+".spv")).write_bytes(binary)
                    (opt.out / (name+".glsl")).write_bytes(src)
                print(f"{name}: {n} bytes of SPIR-V")
            finally:
                fn("result_release",None,p)(result)
    finally:
        fn("compile_options_release",None,p)(options)
        fn("compiler_release",None,p)(compiler)
if __name__ == "__main__":
    main()
