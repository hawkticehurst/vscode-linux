# Visual Studio Code Flatpak / AppImage

A set of automated build pipelines for VS Code Stable and VS Code Insiders Flatpak and AppImage distributions.

## Install

Stable releases are built manually. Insiders releases are checked four times daily (`02:23`, `10:23`, `14:23`, and `20:23` UTC, timed after upstream Insiders build and CDN propagation windows) and published automatically when a new upstream Insiders archive is detected.

Check the latest published builds on the Releases page: https://github.com/hawkticehurst/vscode-linux/releases.

After downloading a release asset, install or run it from the directory where it was saved:

```sh
# Optional: verify whichever release files you downloaded against SHA256SUMS
sha256sum --ignore-missing --check SHA256SUMS

# Stable Flatpak build artifact
flatpak install --user ./vscode-flatpak-stable.flatpak

# Insiders Flatpak build artifact
flatpak install --user ./vscode-flatpak-insiders.flatpak

# Stable AppImage build artifact
chmod +x ./vscode-appimage-stable.AppImage
./vscode-appimage-stable.AppImage

# Insiders AppImage build artifact
chmod +x ./vscode-appimage-insiders.AppImage
./vscode-appimage-insiders.AppImage
```

The AppImages expose canonical `com.visualstudio.code.desktop` and
`com.visualstudio.code.insiders.desktop` entries with `vscode://` /
`vscode-insiders://` URL handling, CLI command forwarding (`--version`,
`--install-extension`, `tunnel`, etc.), and `StartupWMClass` / `desktopName`
alignment so Wayland and X11/XWayland desktops (including Gear Lever) match
running windows to the packaged icons.

The AppImages also embed AppImage update information for this repository.
Compatible tools such as Gear Lever can discover updates automatically; Stable
tracks the latest regular GitHub release, while Insiders tracks the latest
prerelease. Each release includes the corresponding `.zsync` metadata used for
bandwidth-efficient updates.

> **Ubuntu 24.04+ / restricted user namespaces note (AppImage):** AppImages mount via FUSE with `nosuid`, so Electron's SUID `chrome-sandbox` helper cannot be used. On systems that restrict unprivileged user namespaces (such as Ubuntu 24.04+ AppArmor defaults), create a local AppArmor profile for the AppImage or launch with `--no-sandbox`.

For a GUI-based Flatpak experience, you can also use [Warehouse](https://flathub.org/en/apps/io.github.flattool.Warehouse) to manage the installation of these apps.

## Usage

Once installed, open the application as you would normally via your operating system GUI, or for a CLI-based experience, use these commands:

```sh
# Run Stable
flatpak run com.visualstudio.code

# Run Insiders
flatpak run com.visualstudio.code.insiders
```

### Execute commands on the host system

To run commands on the host system from inside the Flatpak sandbox:

```sh
host-spawn <COMMAND>
```

Or using the built-in `flatpak-spawn`:

```sh
flatpak-spawn --host <COMMAND>
```

### Use host shell in the integrated terminal

To use your host system's shell in the VS Code integrated terminal, go to **File → Preferences → Settings**, search for `terminal.integrated.profiles.linux`, and click **Edit in settings.json**.

Using `host-spawn` (recommended):

```json
{
  "terminal.integrated.defaultProfile.linux": "bash",
  "terminal.integrated.profiles.linux": {
    "bash": {
      "path": "/app/bin/host-spawn",
      "args": ["bash"],
      "icon": "terminal-bash",
      "overrideName": true
    }
  }
}
```

Using `flatpak-spawn`:

```json
{
  "terminal.integrated.defaultProfile.linux": "bash",
  "terminal.integrated.profiles.linux": {
    "bash": {
      "path": "/usr/bin/flatpak-spawn",
      "args": ["--host", "--env=TERM=xterm-256color", "bash"],
      "icon": "terminal-bash",
      "overrideName": true
    }
  }
}
```

> **Tip:** Replace `bash` with your preferred shell (`zsh`, `fish`, etc.). The `overrideName` option displays the shell name in the terminal tab.

### SDK extensions for language support

Both Flatpaks use the `org.freedesktop.Sdk//26.08` runtime, which includes basic development tools (gcc, python, etc.). For additional language support, install SDK extensions:

```sh
flatpak install flathub org.freedesktop.Sdk.Extension.dotnet//26.08
flatpak install flathub org.freedesktop.Sdk.Extension.golang//26.08
FLATPAK_ENABLE_SDK_EXT=dotnet,golang flatpak run com.visualstudio.code
```

Both Stable and Insiders also mount Flathub's `com.visualstudio.code.tool` extension point (branch `26.08`) for utilities such as Podman:

```sh
flatpak install flathub com.visualstudio.code.tool.podman//26.08
```

Use `flatpak search <TEXT>` to discover more extensions.

To see what's currently available inside the sandbox:

```sh
flatpak run --command=sh com.visualstudio.code
ls /usr/bin   # shared runtime
ls /app/bin   # bundled with VS Code flatpak
```

## Building

The repository uses a shared reusable GitHub Actions workflow invoked by separate Stable and Insiders release entrypoints, plus a repository lint workflow on pushes and pull requests.

Manifests:

- Stable: [flatpak/stable/com.visualstudio.code.yaml](flatpak/stable/com.visualstudio.code.yaml)
- Insiders: [flatpak/insiders/com.visualstudio.code.insiders.yaml](flatpak/insiders/com.visualstudio.code.insiders.yaml)

GitHub Actions workflows:

- Reusable channel release workflow: [.github/workflows/release-channel.yml](.github/workflows/release-channel.yml)
- Stable release workflow: [.github/workflows/release-stable.yml](.github/workflows/release-stable.yml)
- Insiders release workflow: [.github/workflows/release-insiders.yml](.github/workflows/release-insiders.yml)
- Repository lint workflow: [.github/workflows/lint.yml](.github/workflows/lint.yml)

The Stable workflow is manual and always rebuilds the current Stable Flatpak and AppImage assets before creating or updating a Stable release.

The Insiders workflow checks for new upstream builds at `02:23`, `10:23`, `14:23`, and `20:23` UTC (off-minute slots aligned after upstream's regular `05:05 UTC` / `17:05 UTC` builds and CDN propagation, avoiding top-of-the-hour GitHub Actions queue lag). Manual runs are also enabled and will create or update the current Insiders release on demand. Processed upstream SHAs are tracked with lightweight git tags, release tags include the upstream UTC build timestamp before the short SHA so newer builds for the same VS Code version always sort ahead of older ones, and old Insiders prereleases beyond the newest 14 are pruned automatically.

Artifacts produced by CI:

- Stable Flatpak: `vscode-flatpak-stable.flatpak`
- Insiders Flatpak: `vscode-flatpak-insiders.flatpak`
- Stable AppImage: `vscode-appimage-stable.AppImage`
- Insiders AppImage: `vscode-appimage-insiders.AppImage`
- Stable AppImage update metadata: `vscode-appimage-stable.AppImage.zsync`
- Insiders AppImage update metadata: `vscode-appimage-insiders.AppImage.zsync`
- SHA-256 checksums: `SHA256SUMS`

The AppImages currently target x86-64 Linux and use the same minimum host
library requirements as Microsoft's upstream VS Code tarballs.

### Local builds

Local builds require `curl`, `python3`, `tar`, `zsyncmake` (from your distribution's `zsync` package) for AppImages, and either your distribution's `flatpak-builder` package or `org.flatpak.Builder` from Flathub for Flatpaks (`scripts/build-flatpak.sh` detects either automatically).

```sh
# Install org.flatpak.Builder if your distro does not provide flatpak-builder
flatpak install flathub org.flatpak.Builder

# Build Stable Flatpak
STABLE_URL=$(curl -sIL -o /dev/null -w '%{url_effective}' https://update.code.visualstudio.com/latest/linux-x64/stable)
curl -L --fail -o /tmp/vscode-stable.tar.gz "$STABLE_URL"
STABLE_SHA=$(sha256sum /tmp/vscode-stable.tar.gz | awk '{print $1}')
bash scripts/build-flatpak.sh stable "$STABLE_URL" "$STABLE_SHA" ./vscode-flatpak-stable.flatpak

# Build Insiders Flatpak
INSIDERS_URL=$(curl -sIL -o /dev/null -w '%{url_effective}' https://update.code.visualstudio.com/latest/linux-x64/insider)
curl -L --fail -o /tmp/vscode-insiders.tar.gz "$INSIDERS_URL"
INSIDERS_SHA=$(sha256sum /tmp/vscode-insiders.tar.gz | awk '{print $1}')
bash scripts/build-flatpak.sh insiders "$INSIDERS_URL" "$INSIDERS_SHA" ./vscode-flatpak-insiders.flatpak

# Build Stable AppImage
STABLE_URL=$(curl -sIL -o /dev/null -w '%{url_effective}' https://update.code.visualstudio.com/latest/linux-x64/stable)
curl -L --fail -o /tmp/vscode-stable.tar.gz "$STABLE_URL"
STABLE_SHA=$(sha256sum /tmp/vscode-stable.tar.gz | awk '{print $1}')
bash scripts/build-appimage.sh stable /tmp/vscode-stable.tar.gz "$STABLE_SHA" "local" ./vscode-appimage-stable.AppImage

# Build Insiders AppImage
INSIDERS_URL=$(curl -sIL -o /dev/null -w '%{url_effective}' https://update.code.visualstudio.com/latest/linux-x64/insider)
curl -L --fail -o /tmp/vscode-insiders.tar.gz "$INSIDERS_URL"
INSIDERS_SHA=$(sha256sum /tmp/vscode-insiders.tar.gz | awk '{print $1}')
bash scripts/build-appimage.sh insiders /tmp/vscode-insiders.tar.gz "$INSIDERS_SHA" "local" ./vscode-appimage-insiders.AppImage
```

> **Note:** `url: PLACEHOLDER_URL` and `sha256: PLACEHOLDER` in the manifests are replaced automatically inside a temporary directory by `scripts/build-flatpak.sh`. You do not need to edit the manifests manually for local builds.

## Gear Lever

Stable and Insiders AppImages embed their GitHub update source, so Gear Lever can detect the correct channel without manual source configuration. Stable releases are published as regular releases (`latest`) and Insiders releases as prereleases (`latest-pre`) to keep the two update streams separate.

Notes:

- GitHub release assets are uploaded directly as `.AppImage` and `.flatpak` files, so they appear separately on the Releases page.
- GitHub Actions workflow artifacts are a different feature and are typically downloaded as zip archives. These workflows publish the installable files directly to GitHub Releases.
