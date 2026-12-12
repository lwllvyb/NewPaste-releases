# NewPaste Releases

Signed macOS (`darwin/arm64`) installers and `bsdiff` delta updates for NewPaste.

## One-Click Install / Upgrade

Run in Terminal on any Apple Silicon Mac:

```bash
curl -fsSL https://raw.githubusercontent.com/lwllvyb/NewPaste-releases/main/install.sh | bash
```

Or download the latest signed `.dmg` directly from [Latest Release](https://github.com/lwllvyb/NewPaste-releases/releases/latest).

Once installed, NewPaste automatically checks for Ed25519-signed `bsdiff` incremental updates via **Settings → 软件更新** or **菜单栏 → 检查更新…** without requiring any GitHub token.
