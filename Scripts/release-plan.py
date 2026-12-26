"""Prepare a version locally or print the exact change set for release review."""
import argparse
import plistlib
import re
import subprocess
from pathlib import Path

INFO = Path("Resources/Info.plist")
VERSION = "CFBundleShortVersionString"
BUILD = "CFBundleVersion"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def semver(value):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value):
        raise ValueError("请输入三段版本号，例如 1.4.3，不带 v。")
    return tuple(map(int, value.split(".")))


def prepare(version):
    info = plistlib.loads(INFO.read_bytes())
    if semver(version) <= semver(info[VERSION]):
        raise ValueError("新版本必须高于当前版本。首次发布已有版本可直接运行 plan。")
    if git("status", "--porcelain", "--", str(INFO)):
        raise ValueError("Info.plist 有未提交改动，请先检查。")
    build = str(int(info[BUILD]) + 1)
    # Preserve Xcode's formatting. Check the entire document before writing.
    text = INFO.read_text()
    for key, value in ((VERSION, version), (BUILD, build)):
        text, count = re.subn(rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)",
                              rf"\g<1>{value}\g<2>", text)
        if count != 1:
            raise ValueError(f"无法更新 {key}")
        info[key] = value
    if plistlib.loads(text.encode()) != info:
        raise ValueError("版本写入校验失败。")
    INFO.write_text(text)
    print(f"已准备 Layer {version} ({build})。请核对差异并提交版本变更。")


def plan(version):
    target = semver(version)
    info = plistlib.loads(INFO.read_bytes())
    if info[VERSION] != version:
        raise ValueError(f"源码版本为 {info[VERSION]}，与输入不一致。")
    tags = [t for t in git("tag", "--list", "v*").splitlines()
            if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", t)]
    previous = max(tags, key=lambda tag: semver(tag[1:]), default=None)
    if previous:
        if target <= semver(previous[1:]):
            raise ValueError(f"版本已存在或低于已有标签 {previous}。")
        git("merge-base", "--is-ancestor", previous, "HEAD")
        last = plistlib.loads(git("show", f"{previous}:{INFO}").encode())
        if int(info[BUILD]) <= int(last[BUILD]):
            raise ValueError("构建号必须递增。")
    revision = f"{previous}..HEAD" if previous else "HEAD"
    commits = git("log", "--no-merges", "--reverse", "--format=%h %s", revision)
    if not commits:
        raise ValueError("没有可发布的改动。")
    print(f"## Layer {version} · 构建 {int(info[BUILD])}\n")
    print(f"Apple 芯片 · macOS 14+ · 提交 `{git('rev-parse', 'HEAD')}`\n")
    print(f"### 自 {previous} 以来的改动\n" if previous else "### 首次发布\n")
    for line in commits.splitlines():
        sha, _, title = line.partition(" ")
        print(f"- `{title.replace(chr(96), '’')}` ({sha})")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["prepare", "plan"])
    parser.add_argument("version")
    args = parser.parse_args()
    try:
        (prepare if args.command == "prepare" else plan)(args.version)
    except (ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
