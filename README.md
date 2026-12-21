# cofre-login — Omarchy plugin

Fill website logins from Bitwarden **without the AI agent ever seeing the password**,
and answer `sudo` prompts in the same native dialog.

An agent driving your browser (e.g. Claude in Chrome) asks for a login; a polkit-style
card pops up in the Omarchy shell — not in the browser — showing *which agent session asked*
and for which site. You confirm (and unlock Bitwarden if needed); the credentials go
straight from a local daemon into the page through a one-time code. The agent only gets
a status like `filled: username, password`.

![](preview.png)

## How it works

- **`bin/cofre-login servir`** — daemon (Python stdlib only), run by systemd.
  - Talks to the Bitwarden CLI; the session key lives only in memory and auto-locks after 30 min idle.
  - HTTP on `127.0.0.1:47321` only, Host-header check (DNS rebinding), Private Network Access preflight.
  - One-time codes: 60 s, single use, bound to the page origin.
  - A login is offered only on its own address or another one of the same registrable domain, per the
    Public Suffix List (`libpsl`, which curl already needs): `alice.github.io` and `bob.github.io` are strangers.
    Without the library, only the same address. Bitwarden's per-URI match setting is respected.
  - The dialog always shows the address each login was saved for, and marks it when it differs from the page's.
  - Both servers drop a client that has not sent its request within 5 s, and cap open connections,
    running requests and requests waiting for the user.
  - Unix control socket (mode 600, `SO_PEERCRED`); dialog answers are accepted only from the shell process, with a per-dialog nonce.
- **`Service.qml`** — the dialog (master password, confirm fill, pick an account / 2FA method / SSO
  account, save a new login, sudo password). Shows the requesting session: walks the process tree
  to the agent (Claude Code session name, or the agent + working directory).
- **The JS snippet** that `cofre-login pedir <url>` prints contains no secret. It opens a tiny
  `127.0.0.1` popup (works on strict-CSP sites like GitHub) which `postMessage`s the credentials
  to the exact origin and closes itself.
- **sudo:** `extras/askpass` as `SUDO_ASKPASS` shows the same dialog with the command to be run.
  The daemon only answers if the asker's parent is a real `sudo` running as root.

## Install

Requires the [Bitwarden CLI](https://bitwarden.com/help/cli/) (`bw`, logged in once with `bw login`) and Python 3.

```bash
omarchy plugin add https://github.com/iago-leal/omarchy-cofre-login --enable
~/.config/omarchy/plugins/iagoleal.cofre-login/bin/cofre-login instalar
```

`instalar` links `~/.local/bin/cofre-login` to the plugin and enables the user service
`cofre-login.service`. It changes nothing else.

Optional — answer `sudo -A` prompts in the same dialog (add to your shell rc yourself):

```bash
export SUDO_ASKPASS="$HOME/.config/omarchy/plugins/iagoleal.cofre-login/extras/askpass"
```

If the daemon is down, the askpass falls back to `pinentry`.

## Remove

```bash
cofre-login travar          # lock Bitwarden now
cofre-login desinstalar     # stop and remove the service and the ~/.local/bin link
omarchy plugin remove iagoleal.cofre-login
```

Then drop the `SUDO_ASKPASS` line if you added it. Logins saved through the dialog stay in your Bitwarden vault.

## Usage (for agents)

```
cofre-login pedir <exact tab URL> [--para <original site>]   # prints the JS snippet
cofre-login escolher <url> [--para <site>] "<option>" ...     # user picks in the dialog
cofre-login estado | travar
```

1. `cofre-login pedir <url>` → the user confirms in the dialog.
2. Click the username/password/code field (user gesture, so the popup is allowed).
3. Run the printed snippet unchanged in the page; read `window.__cofreLogin` ~2 s later.

Agents must never read field values (`.value`, accessibility tree) or redeem the code outside the page.

## Tests

`python3 tests/test_review.py` — made-up data, a fake `bw`, a private runtime directory.

## Limitations

- Linux + Omarchy shell only; Bitwarden only.
- Strings are in Portuguese and English.
- A malicious page script on the *same origin* could read filled fields — same as any password manager autofill.

MIT licensed.
