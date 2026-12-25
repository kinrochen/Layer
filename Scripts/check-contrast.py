"""Check static palette pairs and the edge notice's explicit color wash.

System blur, vibrancy and composited glass depend on the window server.
These values do not measure the desktop behind the tray or Preferences.
"""
from pathlib import Path
import re

theme = (Path(__file__).resolve().parents[1] / "Sources/Layer/Appearance/Theme.swift").read_text()
pairs = {key: (int(light, 16), int(dark, 16)) for key, light, dark in re.findall(
    r"static let (\w+)\s*=\s*Color\(\s*0x(\w+),\s*0x(\w+)\s*\)", theme)}
opacity = {key: float(value) for key, value in re.findall(
    r"static let (light|dark)ShellOpacity\s*=\s*(\d\.\d+)", theme)}


def components(color):
    return [((color >> shift) & 0xff) / 255 for shift in (16, 8, 0)]


def luminance(channels):
    linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return sum(c * w for c, w in zip(linear, (0.2126, 0.7152, 0.0722)))


def ratio(a, b):
    low, high = sorted((luminance(a), luminance(b)))
    return (high + 0.05) / (low + 0.05)


for mode, appearance in enumerate(("light", "dark")):
    def rgb(name):
        return components(pairs[name][mode])

    # The edge notice uses the fixed ShellBackground overlay from Theme.swift.
    shell = [[v * opacity[appearance] + backdrop * (1 - opacity[appearance])
              for v in rgb("shell")] for backdrop in (0.0, 1.0)]
    minimum = {}
    for name in ("primary", "secondary", "accent", "success", "warning"):
        minimum[name] = min(ratio(rgb(name), bg) for bg in
                            [rgb("paper"), rgb("tool"), rgb("canvas"), rgb("shell"), *shell])
    minimum["main_button"] = ratio(rgb("accent"), rgb("onAccent"))
    minimum["quote"] = ratio(rgb("wheatText"), rgb("wheat"))
    minimum["focus"] = min(ratio(rgb("accent"), rgb(bg)) for bg in ["paper", "canvas", "selected"])
    # With Reduce Transparency, settings groups and workflow rows use solid fills.
    minimum["solid_rows"] = min(ratio(rgb(fg), rgb(bg))
                                for fg in ("primary", "secondary", "accent")
                                for bg in ("paper", "weak", "selected", "shell"))
    print(appearance, " ".join(f"{name}={score:.2f}" for name, score in minimum.items()))
    for name, score in minimum.items():
        if score < (3.0 if name == "focus" else 4.5):
            raise SystemExit(f"{appearance} {name} contrast too low: {score:.2f}")
