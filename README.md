# alefbet

An iOS ssh terminal for one job: attaching to tmux sessions on your Macs from an iPhone or iPad.
It's made for long-running work in tmux (Claude Code sessions, builds) that you want to check on
from the phone.

<p><img src="screenshots/iphone-1-terminal.png" width="220"> <img src="screenshots/iphone-2-sessions.png" width="220"> <img src="screenshots/iphone-3-hosts.png" width="220"></p>

- **Key only, no passwords.** alefbet makes a P-256 key in the device's Secure Enclave, so the
  private half never leaves the phone. Add its public key to `~/.ssh/authorized_keys` on each Mac
  (the key button shows it, plus a ready-to-paste command).
- **Trust on first use.** A host's key is saved on the first connection. After that, only that key
  is accepted, and a changed key stops the connection with both keys shown.
- **tmux first.** Open a host to see its tmux sessions (newest first), attach to one or start a new
  one. tmux runs through a login shell, so Homebrew's tmux is found.
- **Links.** `alefbet://attach?host=<name>&session=<tmux session>` opens a session directly.
  Without `session` it opens the host's session list. An unknown host opens the editor, prefilled.
- Hosts are reached by name or IP. Tailscale works well for this.

## Build

Needs Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
and an Apple developer team.

```sh
xcodegen generate          # Alefbet.xcodeproj from project.yml (not committed)
open Alefbet.xcodeproj     # or:
./build.sh                 # build Release and install on the connected iPhone
```

Set `DEVELOPMENT_TEAM` and the bundle ID in `project.yml` to your own. The first build asks you to
trust SwiftTerm's build plugin in Xcode once.

## Setting up from the Mac

Without typing on the phone: alefbet writes its public key to `Documents/alefbet.pub` in its data
container, and on launch reads hosts from `Documents/hosts-import.json`:

```json
[{ "name": "mkpro", "hostname": "mkpro", "user": "me", "port": 22 }]
```

Hosts are added, or updated by name. Move files with `xcrun devicectl device copy from|to
--domain-type appDataContainer --domain-identifier <bundle id>`. Failures are logged to
`Documents/alefbet.log`.

## Built on

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm): the terminal emulator and view
- [swift-nio-ssh](https://github.com/apple/swift-nio-ssh) and swift-nio: the ssh client

The icon is drawn by `tools/icon.swift` (`swift tools/icon.swift Assets.xcassets/AppIcon.appiconset/icon.png`).

## License

MIT, see [LICENSE](LICENSE).
