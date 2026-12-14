# Flow Better

Mac dictation you start and stop with one key. Tap Control+Command, talk, tap it again, and the text pastes wherever your cursor is. Speech recognition runs on your Mac with Apple's on-device engine, so your voice never leaves the machine and there's no AI rewrite.

## What it does

- Control+Command starts listening, and a small box at the bottom of the screen shows the words as you say them. Tap Control+Command again to paste. Escape cancels.
- Cleanup is light and uses no AI. Apple supplies the punctuation. Flow Better drops "um" and "uh," fixes the stray periods Apple adds when you pause to think, and applies your dictionary.
- You keep your own dictionary: add names and terms it should spell your way, plus "heard as" fixes (say it hears "clawed" when you mean "Claude"). To add a word from anywhere, select it and press Control+Command+=.
- After a paste, it rereads the text box a few times. If you fix the same name or term twice, it learns the fix. It leaves ordinary word edits alone. This only works in apps that share their text with macOS Accessibility.
- Every dictation is saved in History, where you can search and copy it.
- Pick the mic in Settings, or leave it on Automatic, which uses your Mac's default input. With "Keep the mic ready" on (the default), the mic stays open between dictations so your first word doesn't get clipped. The audio stays in memory and is never saved.

The first time you open it, Flow Better turns on Start at login. You can switch that off in Settings, and it stays off.

Your dictionary, learned fixes and history are kept in `~/Library/Application Support/Flow Better/`.

## Install

You don't need to know how to code. It takes about ten minutes, most of it waiting on Apple's download.

1. Check your Mac's version: Apple menu, then About This Mac. You need macOS 26 or newer.
2. Open Terminal (in Applications, inside the Utilities folder).
3. Paste this line and press Return, then click Install on the box that comes up. It installs Apple's free developer tools, which is how Flow Better gets built on your Mac. Wait for it to finish.

   ```
   xcode-select --install
   ```

4. Paste these lines into Terminal one at a time, pressing Return after each. The last one opens the app.

   ```
   git clone https://github.com/dobetterplus/flow-better.git
   cd flow-better
   ./build.sh --install
   open "/Applications/Flow Better.app"
   ```

Flow Better is now in your Applications folder.

## First run

1. Tap Control+Command and say something. macOS asks for Microphone and Speech Recognition. Allow both.
2. Flow Better also needs Accessibility, so the shortcut works in every app and it can paste for you. Open System Settings, then Privacy & Security, then Accessibility, and turn Flow Better on.
3. If the shortcut doesn't respond after that, quit Flow Better from its icon in the menu bar and open it again.

Click Flow Better in the Dock to open its window. That's where you'll find your dictionary, your history and the settings.

## Update

To get the newest version, open Terminal and paste:

```
cd flow-better && git pull && ./build.sh --install
```

Then quit Flow Better and open it again. If the shortcut stops working after an update, turn Flow Better off and back on under Accessibility (step 2 above).

## For developers

Flow Better uses only Apple frameworks: SpeechAnalyzer for recognition, and no outside packages. `swift build -c release` builds it. `./build.sh` alone builds `build/Flow Better.app` without installing it.

`build.sh` signs the app with a local certificate named "Notetaker Local Signing" if you have one, and signs ad hoc if you don't. With ad hoc signing, macOS may ask for permissions again after each rebuild. The bundle ID is `com.chriscordon.flowbetter`. If you fork the app, change it in `build.sh` and `Info.plist`.

To check your build, run `.build/release/FlowBetter --selftest`. It tests the cleanup and learning rules on temporary files and doesn't touch the mic or your real data.

## License

The code is MIT licensed (see `LICENSE`). The Sora fonts in `Resources/Fonts` are under the SIL Open Font License (see `Resources/Fonts/OFL.txt`).

The DoBetter name, logo and app icons (including `AppIcon.icns`, `icon/icon-art.swift` and the logo in `LogoSVG.swift`) are not covered by the license. Please don't use them in your own releases.
