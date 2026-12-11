# HanYoung

**English** | [한국어](README.ko.md)

**Website:** [itchworks.net/en/hanyoung](https://itchworks.net/en/hanyoung)

A macOS menu bar app that switches between Korean and English quickly with the right Command (⌘) key.

## Why I made it

I use a Happy Hacking Keyboard with my Mac, and I switch between Korean and English with the right Command key, like the Han/Yeong key on Windows. I first set this up with Karabiner-Elements, but one day switching started to lag by half a beat. When I switched quickly while typing, the first letter often came out in the previous language.

So I wanted an app that does one thing, fast:

- Pressing right Command switches the language **immediately**
- The first letter lands in the new language, even when typing fast
- It starts when the Mac starts

## Features

The menu bar shows the current input language as `한` (Korean) or `A` (English). You can turn each feature on or off from the menu.

| Menu item | What it does | Default |
|---|---|---|
| Right ⌘ switches Korean/English | Switch with right ⌘ on external keyboards | On |
| Also on the built-in MacBook keyboard | Apply the same to the MacBook's own keyboard | Off |
| Korean keyboard's 한/영 key switches | Switch with the dedicated 한/영 key on Korean keyboards | On |
| Left ⌃Space → F19 | Turn left ⌃Space into F19 | On |
| Esc switches to English | Switch to English when you press Esc | Off |
| English when switching to Terminal | Switch to English when you move to Terminal or iTerm | Off |
| Open at Login | Start HanYoung when you log in | Off |

If you use ⌃Space for something else, turn off **Left ⌃Space → F19**.

## Language

The menu follows your Mac's language: Korean on a Korean Mac, English everywhere else. To pick one yourself, use **Language / 언어** in the HanYoung menu.

## Install

You need an Apple Silicon Mac with macOS 14 or later. So far it has only been tested on macOS 27. You need one Korean and one English input source. HanYoung remembers the ones you use (for example 3-Set Korean or U.S.) and switches between them. Until you pick others, it uses **ABC** and **2-Set Korean**.

1. Download the DMG file from [Releases](https://github.com/taeStyle/HanYoung/releases/latest), open it, and drag `HanYoung.app` to the Applications folder. From then on the app tells you when a new version is out and can update itself.
2. Open the app. It isn't signed with an Apple certificate, so macOS may block it. If it does, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. On the same page, open **Accessibility** (the name may differ between macOS versions) and turn on HanYoung. It's ready when the `!` disappears from the menu bar.
4. Turn on **Open at Login** in the HanYoung menu.

If Karabiner-Elements is controlling the same keyboard, HanYoung's right ⌘ setting may not take effect.

## How it switches quickly

1. macOS key mapping turns right ⌘ on external keyboards (and the 한/영 key on Korean keyboards) into F18.
2. When the app receives F18, it changes the input source directly.
3. The app you're typing in needs a brief moment to pick up the new input source. Keys typed in that moment are held for up to 0.02 seconds by default, then passed on in order.
4. Right after you switch to another app, that app sometimes puts the old input source back while it gets ready. For a short moment after each switch, HanYoung checks again and switches back if that happened.

**Test and Tune Switching** in the menu sends real key presses to its own window, compares several methods, and saves the most accurate one.

## Privacy

The app receives key events so it can handle the language key. It doesn't store or send what you type, and it uses the internet only to check for new versions.

## Build it yourself

You need the Xcode command line tools.

```bash
./build.sh
```

Copy `build/HanYoung.app` to your Applications folder. A new build doesn't keep the permission you granted before, so remove HanYoung from the permission list and add it again.

## Troubleshooting

- **The menu bar shows `한!` or `A!`:** The permission isn't active. Remove HanYoung from the permission list and add it again.
- **The first letter comes out in the previous language:** Run **Test and Tune Switching** from the menu.

## License

[MIT](LICENSE)

---

Built with [Claude Code](https://claude.com/claude-code).
