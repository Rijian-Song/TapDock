<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b>
</p>

<p align="center">
  <img src="Resources/AppIcon-1024.png" width="120" alt="TapDock">
</p>

<h1 align="center">TapDock</h1>

<p align="center">点击当前最前应用的 Dock 图标，把它收起来。再点一次，它就会回来。</p>

<p align="center">
  <img src="docs/tapdock-demo.gif" width="720" alt="点击最前应用的 Dock 图标把它收起，再点一次唤回">
</p>

## 它做什么

- 点击最前应用的 Dock 图标把它收起来：隐藏，或最小化窗口。在菜单栏弹出面板里选择。
- 再点一次同一图标，应用就会回来。
- 照顾触控板：短暂等待，忽略「轻点来点按」和三指拖移可能留下的多余点击。

## 安装

从[最新 Release](https://github.com/Rijian-Song/TapDock/releases/latest) 下载 DMG，拖到「应用程序」，首次打开时授予辅助功能权限（菜单栏弹出面板里的按钮）。「登录时打开」可选。Apple Silicon，macOS 13 及以上。

若 Gatekeeper 拦截：`xattr -dr com.apple.quarantine /Applications/TapDock.app`

## 从源码构建

```bash
./scripts/build.sh
```

`--universal` 构建 arm64 与 x86_64。`--zip` 会在 `dist/` 里再生成一个 zip。

## 署名与许可

基于 [Songhoonma/WinDock](https://github.com/Songhoonma/WinDock)（MIT）。

MIT。详见 [LICENSE](LICENSE)。

Copyright (c) 2026 Rijian Song  
Copyright (c) 2026 L2M Group Ltd.
