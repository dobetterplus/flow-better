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

## Requirements

- macOS 26 or later (Flow Better uses Apple's SpeechAnalyzer).
- The Swift toolchain. The Xcode Command Line Tools are enough; you don't need full Xcode. Install them with `xcode-select --install`.
- Three permissions, which macOS asks for the first time you use it: Microphone, Speech Recognition and Accessibility. Accessibility is what lets the hotkey work in every app and lets Flow Better paste for you.

It uses only Apple frameworks, so there's nothing else to install.

## Build

```
git clone https://github.com/dobetterplus/flow-better.git
cd flow-better
./build.sh --install
open "/Applications/Flow Better.app"
```

`./build.sh` alone builds `build/Flow Better.app` without installing it.

`build.sh` signs the app with a local certificate named "Notetaker Local Signing" if you have one. If you don't, it signs ad hoc. Ad hoc works, but after each rebuild macOS may ask again for the permissions, and you may need to turn Flow Better off and back on under System Settings > Privacy & Security > Accessibility. The bundle ID is `com.chriscordon.flowbetter`. If you fork the app, change it in `build.sh` and `Info.plist`.

To check your build, run `.build/release/FlowBetter --selftest`. It tests the cleanup and learning rules on temporary files and doesn't touch the mic or your real data.

## License

The code is MIT licensed (see `LICENSE`). The Sora fonts in `Resources/Fonts` are under the SIL Open Font License (see `Resources/Fonts/OFL.txt`).

The DoBetter name, logo and app icons (including `AppIcon.icns`, `icon/icon-art.swift` and the logo in `LogoSVG.swift`) are not covered by the license. Please don't use them in your own releases.
