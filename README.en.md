# HanYoung

[한국어](README.md) | **English**

A macOS menu bar app that switches between Korean and English quickly with the right Command (⌘) key.

## Why I made it

I use a Happy Hacking Keyboard with my Mac, and I switch between Korean and English with the right Command key, like the Han/Yeong key on Windows. I first set this up with Karabiner-Elements, but one day switching started to lag by half a beat. When I switched quickly while typing, the first letter often came out in the previous language.

So I wanted an app that does one thing, fast:

- Pressing right Command switches the language **immediately**
- The first letter lands in the new language, even when typing fast
- It starts when the Mac starts

## Features

The menu bar shows the current input language as `한` (Korean) or `A` (English). You can turn each feature on or off from the menu. The menu itself is in Korean.

| Feature | Menu item | Default |
|---|---|---|
| Switch with right ⌘ on external keyboards | 오른쪽 ⌘ 로 한/영 전환 | On |
| Also apply to the built-in MacBook keyboard | 맥북 내장 키보드에도 적용 | Off |
| Turn left ⌃Space into F19 | 왼쪽 ⌃Space → F19 | On |
| Switch to English when you press Esc | Esc 누르면 영문으로 | Off |
| Switch to English when you move to Terminal or iTerm | 터미널로 이동하면 영문으로 | Off |
| Start at login | 로그인할 때 자동 실행 | Off |

If you use ⌃Space for something else, turn off **왼쪽 ⌃Space → F19**.

## Install

You need an Apple Silicon Mac with macOS 14 or later. So far it has only been tested on macOS 27. The **ABC** and **2-Set Korean** input sources must be enabled.

1. Download the zip file from [Releases](https://github.com/taeStyle/HanYoung/releases/latest), unzip it, and move `HanYoung.app` to your Applications folder.
2. Open the app. It isn't signed with an Apple certificate, so macOS may block it. If it does, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. On the same page, open **Accessibility** (the name may differ between macOS versions) and turn on HanYoung. It's ready when the `!` disappears from the menu bar.
4. Turn on **로그인할 때 자동 실행** (start at login) in the HanYoung menu.

If Karabiner-Elements is controlling the same keyboard, HanYoung's right ⌘ setting may not take effect.

## How it switches quickly

1. macOS key mapping turns right ⌘ on external keyboards into F18.
2. When the app receives F18, it changes the input source directly.
3. The app you're typing in needs a brief moment to pick up the new input source. Keys typed in that moment are held for up to 0.02 seconds by default, then passed on in order.

**전환 테스트 및 자동 조정** (test and tune) in the menu sends real key presses to its own window, compares several methods, and saves the most accurate one.

## Privacy

The app receives key events so it can handle the language key. It doesn't store or send what you type, and it has no network features.

## Build it yourself

You need the Xcode command line tools.

```bash
./build.sh
```

Copy `build/HanYoung.app` to your Applications folder. A new build doesn't keep the permission you granted before, so remove HanYoung from the permission list and add it again.

## Troubleshooting

- **The menu bar shows `한!` or `A!`:** The permission isn't active. Remove HanYoung from the permission list and add it again.
- **The first letter comes out in the previous language:** Run **전환 테스트 및 자동 조정** from the menu.

---

Built with [Claude Code](https://claude.com/claude-code).
