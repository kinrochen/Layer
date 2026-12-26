#!/bin/bash
# Only ship reviewed tools and the four parts of a v1 package.
bundled_plugins=(NightTrain Teleprompter Palette)

copy_bundled_plugins() {
    local resources="$1" name
    for name in "${bundled_plugins[@]}"; do
        mkdir -p "$resources/$name.layerplugin"
        cp "Plugins/$name.layerplugin/"{manifest.json,view.html,style.css,main.js} "$resources/$name.layerplugin/"
    done
}
