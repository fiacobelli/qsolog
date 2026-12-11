#!/bin/zsh
create-dmg \
  --volname "Log599 Installer" \
  --window-pos 200 120 \
  --window-size 800 400 \
  --icon-size 100 \
  --icon "Log599.app" 200 190 \
  --hide-extension "Log599.app" \
  --app-drop-link 600 190 \
  "build/log599.dmg" \
  "build/macos/Build/Products/Release/Log599.app"
