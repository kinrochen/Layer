#!/usr/bin/env python3
"""Build a starter or lint a Layer v1 directory. Only the bundled test runs trusted plugin code."""
import argparse
import json
import math
import os
import re
import shutil
import stat
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
TEMPLATE = HERE / "templates" / "AspectRatio.layerplugin"
LIMIT = {"manifest.json": 65536, "view.html": 131072, "style.css": 131072, "main.js": 524288}
EXPORTS = HERE / "check-module.mjs"


class Invalid(Exception):
    def __init__(self, field, message):
        self.field = field
        super().__init__(message)


class DependencyError(Exception):
    pass


def read_package(root):
    if root.suffix != ".layerplugin" or root.is_symlink() or not root.is_dir():
        raise Invalid("package", "请选择以 .layerplugin 结尾的普通目录，不接受符号链接")
    result = {}
    for entry in sorted(root.iterdir()):
        name = entry.name
        if not stat.S_ISREG(entry.lstat().st_mode):
            raise Invalid(name, "只接受普通文件，禁止符号链接和子目录")
        if name == ".DS_Store":
            continue
        if name not in LIMIT:
            raise Invalid(name, "包内出现未声明的文件")
        with entry.open("rb") as file:
            raw = file.read(LIMIT[name] + 1)
        if len(raw) > LIMIT[name]:
            raise Invalid(name, f"超过 {LIMIT[name]} 字节")
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as error:
            raise Invalid(name, "请保存为 UTF-8") from error
        if text.startswith("\ufeff") or "\0" in text or not text.strip():
            raise Invalid(name, "文件为空，或含有 BOM、空字符")
        result[name] = text
    for name in LIMIT:
        if name not in result:
            raise Invalid(name, "缺少必需文件")
    return result


def parse_manifest(source):
    def unique(pairs):
        obj = {}
        for key, value in pairs:
            if key in obj:
                raise Invalid("manifest.json", f"字段重复 {key!r}")
            obj[key] = value
        return obj

    try:
        obj = json.loads(source, object_pairs_hook=unique)
        # Reject non-JSON numeric literals, overflow and unpaired UTF-16 surrogates.
        json.dumps(obj, ensure_ascii=False, allow_nan=False).encode("utf-8")
        return obj
    except (ValueError, RecursionError) as error:
        raise Invalid("manifest.json", f"无效的 JSON，{error}") from error


def validate_schema(value, rule, path):
    """Implement only the keywords used by the bundled manifest schema."""
    types = {"object": dict, "array": list, "string": str, "integer": int}
    expected = rule["type"]
    if type(value) is not types[expected]:
        raise Invalid(path, f"必须是 {expected}")
    if "const" in rule and value != rule["const"]:
        raise Invalid(path, f"当前仅支持 {rule['const']}")
    if expected == "object":
        fields = rule.get("properties", {})
        for name in rule.get("required", []):
            if name not in value:
                raise Invalid(f"{path}.{name}", "缺少必填字段")
        for name, part in value.items():
            if name in fields:
                validate_schema(part, fields[name], f"{path}.{name}")
            elif rule.get("additionalProperties") is False:
                raise Invalid(f"{path}.{name}", "未知字段")
    elif expected == "string":
        if not rule.get("minLength", 0) <= len(value) <= rule["maxLength"]:
            raise Invalid(path, "字符串长度超出范围")
        if not re.fullmatch(rule["pattern"], value):
            raise Invalid(path, rule.get("description", "格式不符合 manifest.schema.json"))
    elif expected == "array" and len(value) > rule["maxItems"]:
        raise Invalid(path, rule["description"])
    elif expected == "integer" and "minimum" in rule:
        if not rule["minimum"] <= value <= rule["maximum"]:
            raise Invalid(path, f"应在 {rule['minimum']} 至 {rule['maximum']} 之间")


def check_value(value, path, depth=0):
    if depth > 12:
        raise Invalid(path, "状态嵌套超过 12 层")
    if isinstance(value, dict):
        for key, child in value.items():
            if key in ("__proto__", "constructor", "prototype"):
                raise Invalid(path, f"不得使用保留字段 {key}")
            check_value(child, path + "." + key, depth + 1)
    elif isinstance(value, list):
        for index, child in enumerate(value):
            check_value(child, f"{path}[{index}]", depth + 1)
    elif type(value) in (int, float):
        if abs(value) > 9007199254740991 or not math.isfinite(value):
            raise Invalid(path, "数值超出范围")


def check_manifest(text):
    manifest = parse_manifest(text)
    schema = json.loads((HERE / "manifest.schema.json").read_text(encoding="utf-8"))
    validate_schema(manifest, schema, "manifest.json")
    size = manifest["size"]
    for axis in ("Width", "Height"):
        if size[axis.lower()] < size["min" + axis]:
            raise Invalid("manifest.json.size." + axis.lower(), "初始尺寸不能小于最小尺寸")
    defaults = manifest["defaults"]
    check_value(defaults, "manifest.json.defaults")
    compact = json.dumps(defaults, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if len(compact) > 32768:
        raise Invalid("manifest.json.defaults", "设置和数据合计不得超过 32 KiB")
    return manifest


TAGS = set(("div section article header footer aside p span strong b em small h1 h2 h3 "
            "ol ul li pre code table thead tbody tr td th button label input output "
            "select option textarea progress meter canvas br hr").split())
ATTRS = set(("class id role lang dir hidden for type value min max step required "
             "readonly disabled checked selected placeholder minLength maxLength rows "
             "inputmode autocomplete width height colspan rowspan scope").lower().split())
INPUT_TYPES = set("text number search checkbox radio range color date time".split())


def check_view(text):
    # v1 accepts a deliberately small, XML-well-formed subset of HTML.
    if "<!" in text or "<?" in text:
        raise Invalid("view.html", "不要使用 DOCTYPE、实体声明、注释或处理指令")
    try:
        root = ET.fromstring(text)
    except ET.ParseError as error:
        raise Invalid("view.html", f"必须为单根、闭合的 HTML 片段，{error}") from error
    if root.tag not in ("div", "section", "article"):
        raise Invalid("view.html", "根元素只能是 div、section 或 article")
    ids, targets = set(), set()
    for element in root.iter():
        if element.tag not in TAGS:
            raise Invalid("view.html", f"不支持元素 {element.tag}")
        for attr in element.attrib:
            if attr not in ATTRS and not re.fullmatch(r"(?:aria|data)-[a-z][a-z0-9-]*", attr):
                raise Invalid("view.html", f"不支持属性 {attr}")
        if element.tag == "input" and element.get("type", "text") not in INPUT_TYPES:
            raise Invalid("view.html", "不支持此输入框类型")
        if element.tag == "button" and element.get("type") != "button":
            raise Invalid("view.html", '按钮请使用 type="button"')
        if element.tag in ("input", "br", "hr") and (len(element) or element.text):
            raise Invalid("view.html", f"{element.tag} 不应包含子内容")
        if "id" in element.attrib:
            name = element.attrib["id"]
            if not re.fullmatch("[A-Za-z][A-Za-z0-9_-]*", name) or name in ids:
                raise Invalid("view.html", f"id 重复或格式错误 {name!r}")
            ids.add(name)
        if "for" in element.attrib:
            targets.update(element.attrib["for"].split())
    if targets - ids:
        raise Invalid("view.html", "for 引用了不存在的元素")


def check_module(source):
    node = shutil.which("node")
    if not node:
        raise DependencyError("未找到 Node.js，需要 Node 18 或以上以检查 ES 模块")
    try:
        result = subprocess.run(
            [node, "--no-warnings", "--experimental-vm-modules", str(EXPORTS)],
            input=source, text=True, encoding="utf-8", capture_output=True, timeout=10,
            env={k: v for k, v in os.environ.items() if k not in ("NODE_OPTIONS", "NODE_PATH")}
        )
    except subprocess.TimeoutExpired as error:
        raise DependencyError("模块检查器超时") from error
    if result.returncode:
        if result.returncode != 1 or "SourceTextModule" in result.stderr:
            raise DependencyError("请使用支持 --experimental-vm-modules 的 Node.js")
        raise Invalid("main.js", result.stderr.strip()[:320])


def check_files(files):
    manifest = check_manifest(files["manifest.json"])
    check_view(files["view.html"])
    # These are diagnostics for obvious mistakes, not a sandbox or an authorization check.
    if re.search(r"@import\b|\b(?:url|image-set)\s*\(", files["style.css"], re.I):
        raise Invalid("style.css", "v1 不允许导入样式或引用外部资源")
    if re.search(r"\b(?:fetch|import|eval|WebSocket|XMLHttpRequest|Worker)\s*\(|"
                 r"\b(?:localStorage|sessionStorage|indexedDB|navigator\.clipboard|webkit\.messageHandlers)\b",
                 files["main.js"]):
        raise Invalid("main.js", "检测到 v1 不支持的外部加载、动态执行、私有存储或系统接口")
    check_module(files["main.js"])
    return manifest


def create(root, identifier, name):
    if root.suffix != ".layerplugin":
        raise Invalid("package", "输出目录名必须以 .layerplugin 结尾")
    if root.exists() or root.is_symlink():
        raise Invalid("package", "目标已经存在，未覆盖")
    files = read_package(TEMPLATE)
    manifest = parse_manifest(files["manifest.json"])
    manifest.update(id=identifier, name=name)
    files["manifest.json"] = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    check_files(files)
    root.mkdir(exist_ok=False)
    for filename, content in files.items():
        with (root / filename).open("x", encoding="utf-8") as file:
            file.write(content)
    return manifest


def main():
    parser = argparse.ArgumentParser(description="Layer 离线插件开发工具 v1")
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("check", "new"):
        command = commands.add_parser(action)
        command.add_argument("directory", type=Path)
        command.add_argument("--json", action="store_true", dest="as_json")
        if action == "new":
            command.add_argument("--id", required=True)
            command.add_argument("--name", required=True)
    args = parser.parse_args()
    try:
        if args.command == "new":
            meta = create(args.directory, args.id, args.name)
            label = "已创建并校验"
        else:
            meta = check_files(read_package(args.directory))
            label = "静态校验通过"
        record = {"ok": True, "id": meta["id"], "version": meta["version"], "apiVersion": meta["apiVersion"]}
        print(json.dumps(record) if args.as_json else f"{label} · {meta['name']} · {meta['id']} · {meta['version']}")
        return 0
    except (Invalid, DependencyError, OSError) as error:
        where = getattr(error, "field", "tool")
        message = str(error)
        if args.as_json:
            print(json.dumps({"ok": False, "field": where, "error": message}, ensure_ascii=False))
        else:
            print(f"{where} · {message}", file=sys.stderr)
        return 1 if isinstance(error, Invalid) else 2


if __name__ == "__main__":
    sys.exit(main())
