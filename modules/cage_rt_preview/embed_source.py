"""Generate embeddable UTF-8 bytes without MSVC's string literal size limit."""
def write_embedded(path, symbol, source):
    data = source.encode("utf-8") + b"\x00"
    rows = []
    for i in range(0, len(data), 24):
        rows.append("    " + ", ".join(str(b) if b < 128 else f"char(0x{b:02x})" for b in data[i:i+24]) + ",")
    path.write_text(f"#pragma once\nstatic constexpr char {symbol}[] = {{\n" + "\n".join(rows) + "\n};\n", encoding="ascii")
