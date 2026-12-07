# Lock In for macOS

Choose the Mac apps you need and set a shared foreground-time goal. Lock In defaults to Microsoft Word when it is installed and starts with a two-hour duration.

## Install and run

1. Download [Lock-In-macOS.zip](https://github.com/UtGong/lock-in-mac/releases/latest/download/Lock-In-macOS.zip) and unzip it. Move **Lock In.app** to Applications. The build supports Apple silicon and Intel Macs on macOS 14 or later.
2. Open Lock In, use **Add Apps…** to choose one or more apps, and enter a duration in minutes. Use the one-minute preset to try it.
3. Click **Start Focus**. Enable **Lock In** in **System Settings → Privacy & Security → Accessibility** on the first run, then click **Start Focus** again. If the app still cannot install its input filter, it will offer to open **Input Monitoring**.

The release is signed locally for integrity. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and use **Open Anyway** for Lock In.

## During a session

- Time counts toward one countdown while any selected app is in front and has a visible window. Locking the screen, sleeping, or switching outside the selected apps pauses the countdown.
- Click **Apps** in the timer to switch to another selected app. You can also click a visible window from a selected app. Lock In covers unselected windows and blocks common shortcuts for leaving the session.
- Click **End…** in the timer and confirm **End Session** to release the lock early. Reaching zero releases it automatically. Both paths preserve open apps and documents. Lock In sends no notifications or sounds.
- Use macOS **Command–Option–Esc** and select **Lock In** if you need to force quit it.

Lock In is a self-imposed focus tool for your Mac account. It runs locally and only engages the input filter during a session. It uses key codes to recognize switching shortcuts and does not record keystrokes, document content, or screen images.

## Build

With the macOS Command Line Tools installed, run:

```sh
bash scripts/check.sh
bash scripts/build.sh
```

The universal app bundle is packaged at `dist/Lock-In-macOS.zip`.
