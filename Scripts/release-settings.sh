#!/bin/bash
# Source from the project root. All release tools read the same version as Xcode.
release_version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
release_build="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
if [[ ! "$release_version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ || ! "$release_build" =~ ^[0-9]+$ ]]; then
    echo "Invalid Layer version in Resources/Info.plist" >&2
    exit 1
fi
release_dir="$PWD/dist/$release_version"
train_version="$(plutil -extract version raw Plugins/NightTrain.layerplugin/manifest.json)"
[[ "$train_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
train_archive="NightTrain-$train_version.zip"
