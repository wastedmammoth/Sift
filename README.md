# Sift

Swipe through your photos and videos. Left deletes, right keeps, up adds to an album. Tap a video to play it.
Sort by newest, oldest or shuffled, or go through one source app at a time.
The source feature uses undocumented iOS information, so this version isn't suitable for the App Store.
Needs iOS 17 or later.

## Install with a Mac (Xcode 16 or later)

1. Open `Sift.xcodeproj`.
2. Click the blue Sift icon, then the Sift target, then Signing & Capabilities. Choose your Apple ID under Team.
   If Xcode says the bundle identifier is taken, change `in.pran.sift` to anything unique.
3. Plug in your iPhone, choose it at the top of the window and press Run.
4. On the iPhone, turn on Settings > Privacy & Security > Developer Mode, and trust yourself in
   Settings > General > VPN & Device Management.

## Install with a Windows PC

GitHub builds the app on one of its Macs, then Sideloadly puts it on your phone.

1. Create a private repository on github.com.
2. Unzip this project. Choose "uploading an existing file" in the repository and drag in everything inside
   the `Sift` folder, including `.github`. Commit.
3. Open the Actions tab. When "Build IPA" finishes, open it and download the `Sift` artifact. Unzip it to get `Sift.ipa`.
4. Install Sideloadly from sideloadly.io, and iTunes from Apple's website (not the Microsoft Store version).
5. Plug in your iPhone, drag `Sift.ipa` into Sideloadly, enter your Apple ID and press Start.
6. On the iPhone, turn on Developer Mode and trust yourself (step 4 above).

If the build fails, the red step in the Actions log shows the error.

## Every 7 days

With a free Apple ID the app stops opening after 7 days. Install it again the same way.
Don't delete the app first, or it forgets which photos you've already sorted.
