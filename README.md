# FaceUnlock

[![Release build](https://github.com/islambazlamit/FaceUnlock/actions/workflows/release.yml/badge.svg)](https://github.com/islambazlamit/FaceUnlock/actions/workflows/release.yml)
[![Latest release](https://img.shields.io/github/v/release/islambazlamit/FaceUnlock?label=download)](https://github.com/islambazlamit/FaceUnlock/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-orange?logo=swift)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

A macOS menu bar app that unlocks your Mac with your face, using the built in webcam. Touch ID keeps working alongside it: whichever recognizes you first unlocks the Mac.

Inspired by [glance](https://github.com/jonnyoo/glance).

> **Convenience, not security.** macOS gives third party apps no way to approve a login, so FaceUnlock types your saved password into the lock screen after it recognizes you. It is not as secure as Touch ID or a strong password, and a good video of you may get past it.

## How it works

1. **Wake:** while the Mac is locked, waking the display or pressing a key starts a camera scan of up to 12 seconds.
2. **Recognize:** Apple Vision finds your face and five landmarks (eyes, nose tip, mouth corners). The face is aligned to a 112×112 crop and run through an ArcFace model, which gives 512 numbers. These are compared with your enrolled samples by cosine similarity.
3. **Liveness:** the scan also checks that the face is live:
   * **Blocking checks:** screen glare around the face, or a phone or tablet frame tightly around it. If either is seen, face unlock is skipped for that wake.
   * **Confirming checks:** a blink (Light). Strong also needs a small head turn that shows 3D depth (nose parallax), which a flat photo can't produce.
4. **Unlock:** after 4 matching frames in a row plus the liveness checks, the app types your password into the login window with synthetic key events sent only to that process. Before every key it checks the screen is still locked, so if Touch ID unlocks first, it stops.

If you start typing your password yourself, the face scan backs off.

## Requirements

* macOS 14 or later
* Xcode command line tools (Swift 5.9 or later)
* A Mac with a camera. Touch ID is optional.

## ⬇️ Download

Get the latest `FaceUnlock-*.zip` from the [Releases page](https://github.com/islambazlamit/FaceUnlock/releases/latest), unzip it and move the app to Applications. It is not notarized, so the first time right click it and choose **Open**; the release notes explain the rest.

## Build and run

```bash
./build.sh
open build/FaceUnlock.app
```

`./build.sh v1.2.3` also writes `build/FaceUnlock-1.2.3.zip`. Pushing a tag like `v1.2.3` makes GitHub Actions build the app and publish it on the Releases page.

On first launch:

1. Grant **Camera** and **Accessibility** access when asked. Accessibility is needed to type the password and to notice key presses at the lock screen.
2. Enroll your face. Turn your head slowly as the window asks.
3. Enter your Mac login password. It is checked against your account, then stored in your login keychain on this Mac only.
4. Run **Test Recognition** from the menu to see your similarity score and liveness readings.

The app is signed ad hoc, so after a rebuild macOS may ask for Accessibility access again.

## Menu

* **Unlock with Face / Unlock with Touch ID:** turn each method on or off.
* **Liveness:** Off, Light (no screens or glare, needs a blink), or Strong (also needs a slight head turn).
* **Require Touch ID for Changes:** enrolling, changing the password, deleting data, or weakening settings asks for your fingerprint first, so someone at your unlocked Mac can't enroll their own face.
* **Test Recognition, Enroll Face, Set Password, Delete All Data.**

## Tuning

The match needs a similarity of at least 0.40 by default. To make it stricter, lower the stored value; this example requires 0.45:

```bash
defaults write local.faceunlock arcThreshold 0.55
```

To check the model, or compare faces in photos without the camera:

```bash
build/FaceUnlock.app/Contents/MacOS/FaceUnlock --selftest photo1.jpg photo2.jpg
```

## Where data lives

* Face embeddings: `~/Library/Application Support/FaceUnlock/faces-arcface.json`, readable by your user only. No images are stored.
* Password: login keychain, service `local.faceunlock`, this device only.

## Credits

The ArcFace model in `Models/ArcFace.mlpackage` is glance's Core ML conversion of InsightFace's `w600k_mbf` model. glance is MIT licensed; see [Models/LICENSE-glance](Models/LICENSE-glance). InsightFace's pretrained models have their own license terms, which say they are for non commercial research use.

## License

MIT, see [LICENSE](LICENSE). The bundled model keeps its own terms, listed under Credits.
