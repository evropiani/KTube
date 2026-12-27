<p align="center"><img src="docs/icon.png" width="128" alt="KTube icon"></p>

# KTube

A YouTube app for iPhone and iPad, in the family of Kinema and Kultr.
Videos play natively in Apple's own player, with no ads and no tracking,
and you can download them or save clips.

## What it does

- **Native playback.** Videos stream as HLS straight into AVPlayer (not a web
  page), the streams YouTube gives its own Apple Vision Pro app, with Picture
  in Picture, AirPlay, background audio and the lock screen controls.
- **No ads, no tracking.** Ads are left out of every feed and never played.
  KTube has no analytics or tracking code and doesn't send YouTube's ad
  pings, or its watch-time pings unless you ask for your YouTube history
  (below). Shared links lose their tracking parameters. SponsorBlock skips
  sponsor reads, privately.
- **Download** a video (MP4 up to 1080p, or just the sound as M4A) to watch
  offline. Downloads appear in the Files app and can go to Photos.
- **Clip** any part of a video, up to three minutes, into a video of its own.
- **YouTube's gestures.** Swipe the video up for full screen and down to
  leave it; drag the page down into the mini player and the mini player up
  again (or down to close it); double-tap the sides to skip, keep tapping to
  skip further; press and hold for 2× speed; pinch to fill the screen; turn
  the phone sideways for full screen, or pull the page down from the title.
  In landscape full screen, swipe the left side for brightness and the right
  side for volume.
- **What's new**: after each update, a page shows once what changed since the
  version you had (Settings → About KTube → What's new opens it again).
- **Shorts** in their own tab, full screen and swiped through like in
  YouTube, loaded ahead so they start at once and sharp, with the Shorts menu:
  the sound's other Shorts, captions, audio language, speed, quality,
  auto-scroll and clear screen. Double-tap a Short to like it, with one of
  five animations.
- **Dubbed videos play in their original language**, or the one you pick.
- **The player's extras:** a queue, a sleep timer, end screens and info cards,
  "most replayed", live chat, ambient mode, and Watch on TV with a TV code.
- **Sign in (optional)** on Google's own page for your feed, subscriptions,
  playlists, likes, comments, notifications and Watch Later, and to switch
  between your channels. Without an account, KTube builds a home feed on the
  phone from what you watch and the channels you follow.
- **Channel groups.** Sort your subscriptions into groups like Music or Tech,
  each with its own feed, with or without an account. They stay on the phone.
- **Home never repeats itself.** A refresh (pull down, or tap Home again)
  leaves out every video Home showed you in the last three days and digs
  further into YouTube's feed for new ones. Signed in, you can let KTube add
  what you watch to your YouTube history (Settings › Account), so YouTube's
  recommendations follow it as in its own app; it's off unless you turn it on.
- Comments, chapters (with buttons to skip to the next or previous one), captions (translated into any language, in the size you
  like), playlists, channel posts, hashtags, voice search, search filters,
  Restricted Mode, history and Watch Later kept on the phone, Kinema's look
  with liquid glass on iOS 26 and four app icons.

## Install

KTube isn't on the App Store. You install it yourself (*sideloading*), and
there are two ways, a cheap one and a free one. Both are explained step by
step in [docs/INSTALL.md](docs/INSTALL.md).

### Cheap: FlareStore

**[FlareStore](https://flarestore.vip/r/evropiani) is by far the easiest
method.** It costs a few dollars for a whole year, needs no computer, and
there is nothing to refresh every week. Get a plan (the cheapest is enough),
install the FlareStore app, add the source
`https://evropiani.com/apps.json` and install KTube from it.
[Step by step](docs/INSTALL.md#cheap-flarestore)

<sub>Referral link: the price is the same for you, and evropiani gets a share.</sub>

### Free: your own Apple ID

Download `KTube.ipa` from the
[latest release](https://github.com/evropiani/KTube/releases/latest) and
install it with a free Apple ID, using [Sideloadly](https://sideloadly.io) or
[AltStore](https://altstore.io) (Windows, macOS),
[Impactor](https://github.com/khcrysalis/PlumeImpactor) (Linux), or SideStore
on the iPhone. It has to be re-signed every 7 days.
[Step by step](docs/INSTALL.md#free-your-own-apple-id)

### Updates

**Source for FlareStore, AltStore and SideStore:**
`https://evropiani.com/apps.json`
Add it once and new versions arrive as updates.

## Open YouTube links in KTube

KTube is in the share sheet: share a YouTube link from the YouTube app
(Share › More), Safari or any other app and tap **KTube**. If your sideloading
tool removed the app's extension, a Shortcut does the same:
[docs/OPEN-IN-KTUBE.md](docs/OPEN-IN-KTUBE.md).

## Signing in, and the risk to your account

KTube's sign-in is Google's own web page in a web view that is Safari in
every way the page can see (the same engine, user agent and cookie store,
nothing injected). Afterwards KTube talks to YouTube exactly as youtube.com
does in Safari, with the same client name, version and signature, and lets
youtube.com refresh the session now and then, as a browser does. Videos are
fetched without your account, so what you watch isn't linked to it, unless
you turn on "Add what I watch to YouTube history" in Settings › Account:
then KTube tells YouTube what you watched, the way youtube.com does, while
the videos themselves still come without your account.

That keeps KTube as close to a normal browser as an app can be, but no
third-party YouTube app can promise Google won't notice it. Using one breaks
YouTube's terms of service. If your account matters to you, use KTube signed
out (subscriptions then stay on the phone), or sign in with a second account.

## Building

- `KTubeCore/`: the YouTube client, parsers, SponsorBlock and captions as a
  Swift package. `swift test --package-path KTubeCore` runs on macOS and
  Linux; `KTUBE_LIVE=1` adds tests against the real YouTube.
- `KTube/`: the SwiftUI app (iOS 17+). Open `KTube.xcodeproj` in Xcode 16 or
  later.
- `tools/make_icon.py` draws the app icons and the logo.
- Every push to `main` builds an unsigned IPA and publishes it as a release
  (`.github/workflows/ios.yml`).

## License

GPL-3.0. KTube isn't made by or connected with YouTube or Google. YouTube is a
trademark of Google LLC.

The license covers the code, not the names “evropiani” and “KTube” or their
logos and icons. If you publish a version of your own, give it another name and
icon.
