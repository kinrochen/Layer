"""Focused contract checks. All generated packages stay in temporary directories."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

KIT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(KIT))
import layer_plugin as kit


class CheckerTests(unittest.TestCase):
    def setUp(self):
        self.src = kit.read_package(kit.TEMPLATE)

    def reject(self, field, files):
        with self.assertRaises(kit.Invalid) as caught:
            kit.check_files(files)
        self.assertEqual(caught.exception.field, field)

    def test_current_template(self):
        self.assertEqual(kit.check_files(self.src)["id"], "example.layer.aspect-ratio")

    def test_manifest(self):
        matrix = [
            ("id", "../main.js"), ("id", "tool"), ("id", "com.me.Example"),
            ("name", " "), ("name", "\n换算"), ("version", "1.2"), ("version", "01.0.0"),
            ("apiVersion", 2), ("apiVersion", True), ("stateVersion", 0),
            ("size.width", 159), ("size.minWidth", 400), ("size.height", 2001),
            ("permissions", ["network"]), ("defaults.settings", []), ("defaults.data", None),
            ("entry", "/tmp/script.js")
        ]
        for key, value in matrix:
            with self.subTest(key=key, value=value):
                obj = json.loads(self.src["manifest.json"])
                dest = obj
                *prefix, last = key.split(".")
                for part in prefix:
                    dest = dest[part]
                dest[last] = value
                path = "size.width" if key == "size.minWidth" else key
                self.reject("manifest.json." + path, {**self.src, "manifest.json": json.dumps(obj)})

    def test_duplicates_bad_numbers_and_unbounded_state(self):
        for text in ['{"id":"a","id":"b"}', '{"x":NaN}', '{"x":1e555}', '{"x":"\\udfff"}']:
            self.reject("manifest.json", {**self.src, "manifest.json": text})
        manifest = json.loads(self.src["manifest.json"])
        for data in [{"big": "字" * 12000}, {"n": 9007199254740992}, {"__proto__": 1}]:
            manifest["defaults"]["data"] = data
            with self.assertRaises(kit.Invalid):
                kit.check_manifest(json.dumps(manifest, ensure_ascii=False))

    def test_directory_boundary(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp) / "A.layerplugin"
            dest.mkdir()
            for name, source in self.src.items():
                (dest / name).write_text(source, encoding="utf-8")
            (dest / ".DS_Store").touch()
            self.assertEqual(kit.read_package(dest), self.src)
            for name in ["style.css", "main.js", "manifest.json", "view.html"]:
                file = dest / name
                file.unlink()
                with self.assertRaises(kit.Invalid):
                    kit.read_package(dest)
                file.write_text(self.src[name], encoding="utf-8")
            bad = dest / "extra"
            bad.touch()
            with self.assertRaises(kit.Invalid):
                kit.read_package(dest)
            bad.unlink()
            script = dest / "main.js"
            script.unlink()
            script.symlink_to(kit.TEMPLATE / "main.js")
            with self.assertRaises(kit.Invalid):
                kit.read_package(dest)
            script.unlink()
            script.write_bytes(b"a" * (kit.LIMIT["main.js"] + 1))
            with self.assertRaises(kit.Invalid):
                kit.read_package(dest)
            script.write_bytes(b"\xff")
            with self.assertRaises(kit.Invalid):
                kit.read_package(dest)

    def test_view_and_style(self):
        for markup in [
            "<div><script/></div>", '<div onclick="test()"></div>', "<div><span></div>",
            '<div><input type="file"/></div>', '<div id="x"><p id="x"/></div>',
            '<section><label for="absent">宽度</label></section>', '<!DOCTYPE html><div/>'
        ]:
            self.reject("view.html", {**self.src, "view.html": markup})
        for css in ['@import "remote";', 'p { background: url(image.png) }']:
            self.reject("style.css", {**self.src, "style.css": css})

    def test_module_syntax_exports_and_no_evaluation(self):
        for source in [
            "export function mount() {}", "export function {", 'import "./other.js";',
            'function f() {} export { f as "mount,unmount,update" }',
            'fetch("http://example.invalid")', 'localStorage.setItem("k", "v")'
        ]:
            self.reject("main.js", {**self.src, "main.js": source})
        # A top-level throw must not run during an inspection.
        kit.check_module('throw new Error("executed");\n' + self.src["main.js"])

    def test_cli_new_and_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "画幅换算.layerplugin"

            def run(*args):
                result = subprocess.run(
                    [sys.executable, "-B", str(KIT / "layer_plugin.py"), *args, "--json"],
                    capture_output=True, text=True, timeout=15)
                return result.returncode, json.loads(result.stdout)

            new = ("new", root, "--id", "org.example.sizes", "--name", "我的尺寸")
            code, record = run(*new)
            self.assertEqual((code, record["id"]), (0, "org.example.sizes"))
            self.assertEqual(kit.check_files(kit.read_package(root))["name"], "我的尺寸")
            self.assertEqual(run("check", root), (0, record))
            script = root / "main.js"
            script.write_text("edited", encoding="utf-8")
            self.assertEqual(run(*new)[0], 1)
            self.assertEqual(script.read_text(), "edited")
            code, record = run("check", root)
            self.assertEqual((code, record["ok"], record["field"]), (1, False, "main.js"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
