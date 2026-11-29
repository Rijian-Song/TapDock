<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="Resources/AppIcon-1024.png" width="120" alt="TapDock">
</p>

<h1 align="center">TapDock</h1>

<p align="center">Click the Dock icon of the frontmost app to tuck it away. Click again to bring it back.</p>

<p align="center">
  <img src="docs/tapdock-demo.gif" width="720" alt="Click the front app's Dock icon to tuck it away, then click again to bring it back">
</p>

## What it does

- Click the Dock icon of the front app to tuck it away — hide it, or minimize its windows. Choose which in the menu-bar popover.
- Click the same icon again to bring the app back.
- Trackpad-friendly: a short pause ignores the extra click that Tap to Click and three-finger drag can leave behind.

## Install

Download the DMG from the [latest Release](https://github.com/Rijian-Song/TapDock/releases/latest), drag TapDock to Applications, and grant Accessibility on first launch (button in the menu-bar popover). Launch at Login is optional. Apple Silicon, macOS 13+.

If Gatekeeper blocks the app: `xattr -dr com.apple.quarantine /Applications/TapDock.app`

## Build from source

```bash
./scripts/build.sh
```

`--universal` builds arm64 and x86_64. `--zip` also writes a zip in `dist/`.

## Credits & license

Based on [Songhoonma/WinDock](https://github.com/Songhoonma/WinDock) (MIT).

MIT. See [LICENSE](LICENSE).

Copyright (c) 2026 Rijian Song  
Copyright (c) 2026 L2M Group Ltd.
