"""Check app-owned UI strings and format argument compatibility."""
from pathlib import Path
import json
import re

root = Path(__file__).resolve().parents[1]
strings = root/"Assets/en.lproj/Localizable.strings"
table = {}
for line in strings.read_text().splitlines():
    pair = re.fullmatch(r'(".*?") = (".*");',line)
    assert pair, line
    key, value = map(json.loads, pair.groups())
    assert key not in table, key
    assert re.findall(r"%[%@d]", key) == re.findall(r"%[%@d]", value), key
    assert not re.search(r"[\u3400-\u9fff]",value), value
    table[key] = value

for file in (root/"Sources").glob("*.swift"):
    for line in file.read_text().splitlines():
        for raw in re.findall(r'"((?:[^"\\]|\\.)*)"', line):
            if not re.search(r"[\u3400-\u9fff]", raw):
                continue
            if raw in ("简体中文", "未", "登录", "认证", "新旧"):
                continue
            assert raw.replace(r"\n","\n") in table, (file.name,raw)
print(f"PASS {len(table)} English strings and format placeholders")
