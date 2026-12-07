# Lock In for macOS

Choose one Mac app and give it a set amount of foreground time. Lock In defaults to Microsoft Word when it is installed and starts with a two-hour duration.

## Install and run

1. Download [Lock-In-macOS.zip](https://github.com/UtGong/lock-in-mac/releases/latest/download/Lock-In-macOS.zip) and unzip it. Move **Lock In.app** to Applications. The build supports Apple silicon and Intel Macs on macOS 14 or later.
2. Open Lock In, choose an app and enter a duration in minutes. Use the one-minute preset to try it.
3. Click **Start Focus**. Enable **Lock In** in **System Settings → Privacy & Security → Accessibility** on the first run, then click **Start Focus** again. If the app still cannot install its input filter, it will offer to open **Input Monitoring**.

The release is signed locally for integrity. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and use **Open Anyway** for Lock In.

## During a session

- Time counts while the chosen app is in front and has a visible window. Switching away, locking the screen, or sleeping pauses the countdown. You can work across windows in the chosen app.
- Lock In hides other apps, blocks common switching shortcuts, and brings the chosen app back if you switch away. The countdown disappears and normal access returns when time runs out. Lock In sends no notifications or sounds.
- Hold **Control–Option–Shift–Esc** for three seconds to end early. macOS **Command–Option–Esc** remains available to force quit **Lock In**.

Lock In is a self-imposed focus tool for your Mac account. It runs locally and only engages the input filter during a session. It uses key codes to recognize switching shortcuts and does not record keystrokes, document content, or screen images.

## Build

With the macOS Command Line Tools installed, run:

```sh
bash scripts/check.sh
bash scripts/build.sh
```

The universal app bundle is packaged at `dist/Lock-In-macOS.zip`.
