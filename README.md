# MSI Remote

A macOS launcher for an existing Ubuntu GNOME Remote Desktop session. It opens an SSH tunnel, launches an embedded FreeRDP SDL viewer, and restores the Ubuntu display layout after disconnect. The optional Magic Mouse helper runs from inside the same app bundle. Its macOS shortcut is **Control–Option–Shift–M**.

The source comes from an Apple silicon Mac paired with the Ubuntu MSI. The status extension targets GNOME Shell 50. The viewer uses FreeRDP 3.33.1 with the bundled SDL patch for reconnection, fullscreen window retention, and input recovery.

## Build

Install the macOS Command Line Tools and supply a FreeRDP SDL app bundle containing `Contents/MacOS/sdl-freerdp`. The build embeds that bundle, builds both Swift executables, signs them locally, and runs the launcher's retry-policy self-test.

```sh
./build-macos.zsh /path/to/Viewer.app ./dist
```

To rebuild the viewer, provide the unmodified [FreeRDP 3.33.1 source](https://github.com/FreeRDP/FreeRDP/releases/tag/3.33.1) and install CMake, a matching FreeRDP library release, SDL3, and SDL3_ttf. The original viewer dynamically links to the Homebrew libraries.

```sh
./viewer/build.zsh /path/to/FreeRDP-3.33.1 ./viewer-dist
./build-macos.zsh ./viewer-dist/Viewer.app ./dist
```

Set `MSI_SIGN_IDENTITY` if you have an appropriate signing identity. Double-click the generated `MSI Remote.app` to connect after configuring the two machines.

## Connect

1. Set up GNOME Remote Desktop on Ubuntu and an SSH alias named `codex-msi` on the Mac. Use key authentication and verify the host key. Use a stable private-network hostname for the alias, and list the Ubuntu computer's advertised `.local` hostname in `MSI_LAN_HOSTS`. The launcher checks its current LAN addresses on each connection and reconnect. When local name discovery or access fails, it uses the SSH alias. Keep host-key verification enabled on both routes. The default desktop port is 3389. The source can also route to an existing GNOME remote login listener on 3391.
2. Copy `settings.example.zsh` to `~/Library/Application Support/MSI Remote/settings.zsh` on the Mac. Set the Ubuntu RDP username and verify the RDP certificate fingerprint against the certificate on the Ubuntu machine. Direct LAN addresses are optional.
3. Set the matching GNOME Remote Desktop password in `~/.local/share/gnome-remote-desktop/mac-client-password` on Ubuntu with owner-only access. The Mac retrieves it over SSH and passes it to the viewer through standard input.
4. For the physical-display status overlay, install the extension from `macos/Resources/msi-remote-status@local` into `~/.local/share/gnome-shell/extensions/` on Ubuntu and enable it in the GNOME desktop session.
5. Open the Mac app. Confirm video, keyboard, pointer, audio, clipboard, disconnect, and the return of the physical display layout.

## Magic Mouse

On each machine, create `~/.config/msi-remote/mouse-address` with the same Bluetooth hardware address on one line. The Mac requires [blueutil](https://github.com/toy/blueutil). Ubuntu requires BlueZ and an interactive desktop session for notifications.

On the Mac, set up a second SSH alias named `msi-mouse` for the Ubuntu account with access to its Bluetooth session. Use the same network-independent routing and host-key verification as the viewer. Open the nested `Contents/Helpers/Magic Mouse Handoff.app` or add it as a login item. The first handoff may ask for Bluetooth access under the MSI Remote name. On Ubuntu, place `request-ubuntu` and `ubuntu-mouse` together in `~/.local/share/magic-mouse-handoff/`, make them executable, and bind your Ubuntu shortcut to `request-ubuntu`. Test the handoff in both directions.

## Macify integration

The macOS wrapper and GNOME status extension live under `macos/`. The Bluetooth handoff and its macOS hotkey live under `mouse/`. The independent cursor rendering source is under `ubuntu/`. The installer uses FreeRDP for the primary connection. Moonlight and RustDesk were alternate viewers in the original setup and can be installed independently if needed.
