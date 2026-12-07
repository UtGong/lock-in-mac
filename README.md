# Lock In for macOS

Choose the Mac apps you need and set a shared foreground-time goal. Lock In defaults to Microsoft Word when it is installed and starts with a two-hour duration.

## Install and run

1. Download [Lock-In-macOS.zip](https://github.com/UtGong/lock-in-mac/releases/latest/download/Lock-In-macOS.zip) and unzip it. Move **Lock In.app** to Applications. The build supports Apple silicon and Intel Macs on macOS 14 or later.
2. Open Lock In, use **Add Apps…** to choose one or more apps, and enter a duration in minutes. Use the one-minute preset to try it.
3. Click **Start Focus** and grant the requested permission under **System Settings → Privacy & Security**. The control setting is called **Accessibility** on earlier macOS versions, **Device Control and Data Access** on macOS 27.0–27.2, and **System & App Protection Override** after the macOS 27.3 split. Click **Start Focus** again after granting access.

The release is signed locally for integrity. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and use **Open Anyway** for Lock In.

If Lock In still asks for access even though its switch is on, quit it and remove that **Lock In** entry from the requested permission pane. Use **+** to add the exact copy in Applications. Enable it, then reopen Lock In. macOS can require a fresh grant after replacing a locally signed build.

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
