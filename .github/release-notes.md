Unlock your Mac with your face or Touch ID, whichever recognizes you first. Works on Apple Silicon and Intel Macs with macOS 14 or later.

## Install

1. Download `FaceUnlock-*.zip` below and unzip it.
2. Move `FaceUnlock.app` to your Applications folder.
3. The app is not notarized by Apple, so macOS blocks it the first time. Either:
   * right click the app, choose **Open**, then **Open** again; or
   * if macOS only offers to move it to the Trash, run this in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/FaceUnlock.app
     ```
     and open it normally.
4. Grant **Camera** and **Accessibility** access when asked, enroll your face, and enter your Mac password.
5. Run **Test Recognition** from the menu bar icon to check it sees you.

See the [README](https://github.com/islambazlamit/FaceUnlock#readme) for how it works and its limits. It is a convenience feature, not a security upgrade.
