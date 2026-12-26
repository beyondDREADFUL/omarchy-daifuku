# Daifuku

![Two rows of round faces in a ring of colored arcs. While agents work, the first row shows only the ring and the eyes and the second the whole face. In both, a yellow arc and an exclamation mark show that one needs you, and a green ring and a smile that it is done](preview.png)

A mochi with a filling. [Mochi](https://github.com/beyondDREADFUL/omarchy-mochi)'s face sits in your [Omarchy](https://omarchy.org) bar, and your [T3 Code](https://t3.codes) agents are the ring around it.

- **The ring** has one arc for every thread, up to six, in the color of what it is doing. It turns a notch when something happens.
- **The words** beside it say what the leading thread is doing.
- **The face** shows a "!" for as long as a question waits, smiles when a thread finishes and sulks when one fails. Rub it to say you have seen the question.
- **A click** opens who needs you, what is running and how much of your Claude session and week you have used.

The usage bars fill with what you have used. The track is lighter up to where an even pace would be by now: fill past it and you are over, stay inside it and you are under.

## Two looks

The ring of agents is there in both. What changes is the face inside it.

| `face` | While agents work | When one needs you, finishes or fails |
|---|---|---|
| `hollow` (default) | Only the ring and the eyes | The face fills in, so you notice it |
| `filled` | The whole face | The whole face |

With no agents running, both show the plain face without a ring. Switch at the bottom of the pop-up, or with `omarchy bar set beyond.daifuku face filled`.

## Install

You need Omarchy's Quattro shell and T3 Code, plus `jq`, `sqlite3` and Python 3. `ssh` is only for linked machines. This adds Daifuku, builds the small program that draws it, and restarts the bar:

```sh
sudo pacman -S --needed gcc pkgconf wayland wayland-protocols
omarchy plugin add https://github.com/beyondDREADFUL/omarchy-daifuku.git --enable
~/.config/omarchy/plugins/beyond.daifuku/native/build.sh
omarchy restart shell
```

If you use T3 Live, turn it off first with `omarchy plugin disable siam.t3-live`. Together they would tell you everything twice.

## Update or remove

Build it again after every update:

```sh
omarchy plugin update beyond.daifuku
~/.config/omarchy/plugins/beyond.daifuku/native/build.sh
omarchy restart shell
```

To remove it, and what it remembered:

```sh
omarchy plugin remove beyond.daifuku
rm -r ~/.local/state/omarchy-daifuku
```

## Use

| Do this | And Daifuku |
|---|---|
| Hover | greets you, and shows a waiting question in full |
| Click | opens or closes the pop-up |
| Click the face five times fast | gets dizzy |
| Rub it | blushes, and drops the "!" |
| Right-click, middle-click | eats a treat, has a party |
| Up, Down, Enter, Esc | pick a thread, open it, close the pop-up |

`omarchy-shell beyond.daifuku toggle` opens the pop-up from a shortcut, and `omarchy-shell beyond.daifuku.face react hop` plays a reaction. All settings are listed in `manifest.json`.

It reads T3 Code's database on this machine, and on up to 16 linked machines it can reach over ssh. It sends a message to a thread only when you press Resume, or when a limit you chose "On reset" for ends. Claude usage comes from `t3 usage limits`, which gives the numbers T3 Code last heard. T3 Code asks Claude every 5 minutes. While the pop-up is open and the numbers are a minute old, Daifuku asks T3 Code to check now, as the refresh button on T3 Code's Limits page does: at most once a minute, and after a check that fails not again for 5 minutes, then 15, then an hour. For that it signs in to T3 Code on this machine with a read-only session, which it takes back right after. Account addresses are not kept.

## Tests

`test/motion/run.sh`, `test/widget/run.sh`, `test/t3/feed.test.sh`, `python3 -I test/t3/limits.test.py`, `node test/t3/model.test.mjs` and `native/test.sh`.

## Thanks

The face is based on [OmiWink](https://github.com/anugrahvibi/OmiWink) by Anugrah Vibi, and the agents on [T3 Live](https://github.com/EhsanulHaqueSiam/omarchy-t3-live) by Ehsanul Haque Siam. MIT licensed, like both.
