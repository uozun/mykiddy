# MyKiddy

**[日本語](README.md)**

<img src="guide/hero.png" width="720" alt="User guide. Two kittens on a window looking down at it">

A free Mac app: a kitten walks around on your screen, chases your mouse cursor, and taps it with its paw.

Two ways to play: **kiddy** (one striped kitten) and **friends** (the kitten and a Munchkin together).

---

## Getting started

**Read this first**

- **Requires** macOS 15 or later (Apple menu → About This Mac).
- **You’ll see one warning from your Mac along the way.** MyKiddy has not been checked by Apple (that needs a paid membership). See [Apple’s explanation](https://support.apple.com/en-us/102445).
- Only follow these steps for a copy you downloaded from this page.

### 1. Download

**[Click here to download (MyKiddy.zip)](../../releases/latest/download/MyKiddy.zip)**

**MyKiddy** appears in your Downloads folder.
(If you only see `MyKiddy.zip`, double-click it.)

### 2. Move it to Applications

Open **Finder** → **Downloads**, then drag **MyKiddy** onto **Applications** in the sidebar. Open **Applications**.

### 3. Double-click MyKiddy

**The first time, you’ll see a message like this. Nothing is broken.**

<img src="guide/open-1-en.svg" width="420" alt="The “Not Opened” dialog. Click “Done”">

Click <kbd>Done</kbd>. Do **not** click the blue <kbd>Move to Trash</kbd>.

The message just closes and **no cat appears yet. That’s expected.** Go on to step 4.

### 4. Tell your Mac it’s OK

1. **Apple menu** (top left) → **System Settings**
2. **Privacy & Security** in the sidebar
3. Scroll down to the **Security** heading (not the very bottom, a little above it)
4. Next to “MyKiddy was blocked”, click <kbd>Open Anyway</kbd>

<img src="guide/open-2-en.svg" width="560" alt="Click “Open Anyway” in the Security section">

5. Click <kbd>Open Anyway</kbd> again, and enter your Mac password

**When the cat appears, you’re done.** From now on, just double-click.

If you can’t find <kbd>Open Anyway</kbd>, do step 3 again (the button stays for about an hour).

## Quitting

Click **🐈‍⬛** near the top right of your screen and choose **Quit**.
To remove the app, quit it and drag MyKiddy to the Trash.

## Menu (🐈‍⬛)

| Item | What it does |
|---|---|
| kiddy | One striped kitten. |
| friends | The kitten (big brother) and the Munchkin (little brother). |
| Quit | The cats go home. |

## Safety

- **Move your mouse and the cat lets go at once.**
- **It never clicks or types.** It only moves the cursor a little.
- **Clicks pass through the cats** to the app underneath.
- **Nothing is sent over the internet.**

## If you see “The cat couldn’t move the cursor”

1. Click <kbd>Open Settings</kbd>.
2. Turn on **MyKiddy** (if it isn’t listed, add it with <kbd>+</kbd>).
3. Choose 🐈‍⬛ → **Quit**, then open MyKiddy again.

## Things to watch for

- Leave the mouse alone and the cats take walks, groom, and fall asleep.
- Stop the cursor near them and they tap it, carry it in their mouth, or push it toward the edge.
- With two cats, they play tag, share the cursor, and sleep next to each other.
- With two cats, lead them into a small window from above and they hang on its top edge and watch.
- With two cats, play a song in Apple’s Music app (in front) and they sit in its window and nod along.
- With two monitors, the cats walk across both (three or more have not been tested).

## For developers

Needs macOS 15+ and Swift 6+ (Xcode or Command Line Tools). Code comments are in Japanese.

```sh
sh scripts/build-app.sh       # build build/MyKiddy.app
sh scripts/package-app.sh     # build the distributable build/MyKiddy.zip
swift run CatSim              # headless check of the cats' behaviour
```

---

## 3D models and license

- The 3D cat models were generated with **[Meshy](https://www.meshy.ai)** (AI), including the initial rig; the rig was then reworked and the cats were animated in Blender.
- **The code is MIT licensed.**
- **The 3D models and their images (`assets/models/*.usdz`, `*-eyes-*.png` and the top picture) are not covered by MIT.**
  You may use and redistribute them unmodified, only as part of MyKiddy. See [`LICENSE`](LICENSE).

## Trademarks

Apple, Mac and macOS are trademarks of Apple Inc. MyKiddy is not affiliated with Apple. The pictures are our own drawings and look different from the real screens.

## Disclaimer

Free and provided **as is**, with no guarantee of support or updates.
