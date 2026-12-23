# Daifuku

A mochi with a filling. [Mochi](https://github.com/beyondDREADFUL/omarchy-mochi)'s face sits in your [Omarchy](https://omarchy.org) bar, and your [T3 Code](https://t3.codes) agents are the ring around it.

- **The ring** has one arc for every thread, up to six, in the color of what it is doing. It turns a notch when something happens.
- **The words** beside it say what the leading thread is doing.
- **The face** shows a "!" for as long as a question waits, smiles when a thread finishes and sulks when one fails. Rub it to say you have seen the question.
- **A click** opens who needs you, what is running and how much is left of your AI plans.

## Two looks

The ring of agents is there in both. What changes is the face inside it.

| `face` | While agents work | When one needs you, finishes or fails |
|---|---|---|
| `hollow` (default) | Only the ring and the eyes | The face fills in, so you notice it |
| `filled` | The whole face | The whole face |

With no agents running, both show the plain face without a ring. Switch at the bottom of the pop-up, or with `omarchy bar set beyond.daifuku face filled`.

## Install

Copy this folder to `~/.config/omarchy/plugins/beyond.daifuku`, then:

```sh
~/.config/omarchy/plugins/beyond.daifuku/native/build.sh
omarchy plugin enable beyond.daifuku
omarchy bar put beyond.daifuku --section centerEnd
omarchy restart shell
```

The build needs `gcc pkgconf wayland wayland-protocols`. Turn T3 Live off first (`omarchy plugin disable siam.t3-live`): together they would tell you everything twice.

## Use

| Do this | And Daifuku |
|---|---|
| Hover | greets you, and shows a waiting question in full |
| Click | opens or closes the pop-up |
| Click five times fast | gets dizzy |
| Rub it | blushes, and drops the "!" |
| Right-click, middle-click | eats a treat, has a party |
| Up, Down, Enter, Esc | pick a thread, open it, close the pop-up |

`omarchy-shell beyond.daifuku toggle` opens the pop-up from a shortcut, and `omarchy-shell beyond.daifuku.face react hop` plays a reaction. All settings are listed in `manifest.json`.

It reads T3 Code's database on this machine, and on linked machines it can reach over ssh. It sends a message to a thread only when you press Resume, or when a limit you chose "On reset" for ends. Plan usage comes from `t3 usage limits`, at most every two minutes and only when you point at the face or open the pop-up; account addresses are not kept.

## Tests

`test/motion/run.sh`, `test/widget/run.sh`, `test/t3/feed.test.sh`, `node test/t3/model.test.mjs` and `native/test.sh`.

## Thanks

The face is based on [OmiWink](https://github.com/anugrahvibi/OmiWink) by Anugrah Vibi, and the agents on T3 Live by Ehsanul Haque Siam. MIT licensed, like both.
