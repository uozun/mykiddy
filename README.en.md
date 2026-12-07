# MyKiddy

**[日本語](README.md)**

A free Mac app: a kitten walks around on your screen, chases your mouse cursor, and taps it with its paw.

There are two cats (an American Shorthair kitten and a Munchkin). Play with one, or with both together.

---

## Getting started

### 1. Download

**[Click here to download (MyKiddy.zip)](../../releases/latest/download/MyKiddy.zip)**

**MyKiddy** appears in your Downloads folder.
(If you only see `MyKiddy.zip`, double-click it.)

### 2. Double-click MyKiddy

**The first time, your Mac will say it can’t open the app. Nothing is broken.**
Click **Done** (do not click “Move to Trash”).

### 3. Tell your Mac it’s OK

1. **Apple menu** (top left) → **System Settings**
2. **Privacy & Security** in the sidebar
3. Scroll down to **Security** and click **Open Anyway**
4. Click **Open Anyway** (or **Open**) again, and enter your Mac password

**When the cat appears, you’re done.** From now on, just double-click.

- If you can’t find “Open Anyway”, do step 2 again (the button stays for about an hour).
- On some macOS versions you click “Open” before “Open Anyway”.

> **Why this happens:** MyKiddy has not been checked by Apple (that needs a paid membership).
> Only do this for a copy you downloaded from this page.
> See [Apple’s explanation](https://support.apple.com/en-us/102445).

**Requires** macOS 15 or later (Apple menu → About This Mac).

## Quitting

Click **🐈‍⬛** near the top right of your screen and choose **Quit**.
To remove the app, quit it and drag MyKiddy to the Trash.

## Menu (🐈‍⬛)

| Item | What it does |
|---|---|
| Let cats touch the cursor | When checked, the cats push a resting cursor. Uncheck it and they never touch it. |
| One cat (kiddy): Kitten / Munchkin | One cat. |
| Two cats (friend): Kitten & Munchkin | The kitten (big brother) and the Munchkin (little brother). |
| Quit | The cats go home. |

## Safety

- **Move your mouse and the cat lets go at once.**
- **It never clicks or types.** It only moves the cursor a little.
- **Clicks pass through the cats** to the app underneath.
- **Nothing is sent over the internet.**

## If you see “The cat couldn’t move the cursor”

1. Click **Open Settings**.
2. Turn on **MyKiddy** (if it isn’t listed, add it with “+”).
3. Click 🐈‍⬛ and turn on “Let cats touch the cursor” again.

## Things to watch for

- Leave the mouse alone and the cats take walks, groom, and fall asleep.
- Stop the cursor near them and they tap it, carry it in their mouth, or push it toward the edge.
- With two cats, they play tag, share the cursor, and sleep next to each other.
- With two cats, lead them into a small window from above and they hang on its top edge and watch.
- With two cats, play a song in Apple’s Music app (in front) and they sit in its window and nod along.

## For developers

Needs macOS 15+ and Swift 6+ (Xcode or Command Line Tools). Code comments are in Japanese.

```sh
./scripts/build-app.sh        # build build/MyKiddy.app
./scripts/package-app.sh      # build the distributable build/MyKiddy.zip
swift run CatSim              # headless check of the cats' behaviour
```

---

## 3D models and license

- The 3D cat models were generated with **[Meshy](https://www.meshy.ai)** (AI), then rigged and animated in Blender.
- **The code is MIT licensed.**
- **The 3D models and their images (`assets/models/*.usdz`, `*-eyes-*.png`) are not covered by MIT.**
  You may use and redistribute them unmodified, only as part of MyKiddy. See [`LICENSE`](LICENSE).

## Disclaimer

Free and provided **as is**, with no guarantee of support or updates.
