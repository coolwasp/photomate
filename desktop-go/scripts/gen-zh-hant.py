#!/usr/bin/env python3
"""从 zh-Hans.json 生成 zh-Hant.json（繁体用语）。"""
import collections
import json
from pathlib import Path

import zhconv

LOCALES = Path(__file__).resolve().parents[1] / "internal" / "i18n" / "locales"

TW_REPLACEMENTS = [
    ("文件", "檔案"),
    ("连接", "連線"),
    ("网络", "網路"),
    ("日志", "日誌"),
    ("软件", "軟體"),
    ("程序", "程式"),
    ("安装", "安裝"),
    ("文件夹", "資料夾"),
    ("打开", "開啟"),
    ("检测", "偵測"),
    ("扫描", "掃描"),
    ("复制", "複製"),
    ("浏览器", "瀏覽器"),
    ("防火墙", "防火牆"),
    ("端口", "連接埠"),
    ("管理员", "系統管理員"),
    ("运行", "執行"),
    ("电脑", "電腦"),
    ("传图", "傳圖"),
    ("调试", "偵錯"),
    ("离线", "離線"),
    ("映射", "對應"),
    ("加载", "載入"),
    ("显示", "顯示"),
    ("窗口", "視窗"),
    ("知道了", "瞭解"),
    ("檢測", "偵測"),
    ("打開", "開啟"),
    ("網絡", "網路"),
]


def to_tw(text: str) -> str:
    s = zhconv.convert(text, "zh-tw")
    s = s.replace("連接埠", "\x00PORT\x00")
    for src, dst in TW_REPLACEMENTS:
        s = s.replace(src, dst)
    s = s.replace("連接", "連線")
    s = s.replace("檔案夾", "資料夾")
    return s.replace("\x00PORT\x00", "連接埠")


def main() -> None:
    hans_path = LOCALES / "zh-Hans.json"
    hant_path = LOCALES / "zh-Hant.json"
    with hans_path.open(encoding="utf-8") as f:
        hans = json.load(f, object_pairs_hook=collections.OrderedDict)

    lines = ["{"]
    items = list(hans.items())
    for i, (key, value) in enumerate(items):
        translated = to_tw(value["other"])
        key_json = json.dumps(key, ensure_ascii=False)
        val_json = json.dumps(translated, ensure_ascii=False)
        comma = "," if i < len(items) - 1 else ""
        lines.append(f'  {key_json}: {{ "other": {val_json} }}{comma}')
    lines.append("}")
    lines.append("")
    hant_path.write_text("\n".join(lines), encoding="utf-8")
    print(f"wrote {hant_path} ({len(items)} keys)")


if __name__ == "__main__":
    main()
