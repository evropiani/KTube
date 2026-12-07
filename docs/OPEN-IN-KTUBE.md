# Open YouTube links in KTube from the Share menu

Since 1.5.0, KTube is in the share sheet itself: share a link from the YouTube
app (Share › More), Safari or any other app and tap **KTube**. If it isn't in
the row of apps, scroll to the end, tap **More** and turn it on.

The share button is an app extension. If your sideloading tool removed it (for
example Sideloadly's "Remove app extensions", or to save an App ID on a free
Apple ID), the Shortcut below does the same. KTube opens links of the form
`ktube://open?url=<YouTube link>`, and the Shortcut builds one from whatever
you share.

Videos, Shorts, live streams, playlists, channels (`@handle` too), searches
and hashtags all open; `youtu.be`, `m.youtube.com` and `music.youtube.com`
links included.

## Build the shortcut (about a minute, once)

1. Open **Shortcuts**, tap **+**, and name the shortcut **Open in KTube**.
2. Tap the **ⓘ** (or the name at the top › Details) and turn on
   **Show in Share Sheet**. Set what it receives to **URLs**, **Safari web
   pages** and **Text** (turn the others off so it only shows up where it fits).
   Under *If there's no input*, choose **Get Clipboard**, so running it from the
   widget or Home Screen opens a copied link.
3. Add these actions, in order:
   1. **Get URLs from Input** — input: *Shortcut Input*. This pulls the link out
      of shared text such as "Watch this! https://youtu.be/…".
   2. **Get Item from List** — *First Item* of *URLs*.
   3. **URL Encode** — *Encode* the *Item from List*. Needed so links with `&`
      (timestamps, playlists) arrive whole.
   4. **Text** — type `ktube://open?url=` and insert the *URL Encoded Text*
      variable right after it, with no space.
   5. **Open URLs** — the *Text*.
4. Tap **Done**.

Finished, it reads:

```
Receive URLs, Safari web pages, Text from Share Sheet
  If there's no input: Get Clipboard
Get URLs from Shortcut Input
Get First Item from URLs
URL Encode Item from List
Text: ktube://open?url=[URL Encoded Text]
Open [Text]
```

## Use it

- **YouTube app:** Share › **More** (the ⋯ button at the end of the row) ›
  **Open in KTube**. The first time, iOS asks whether the shortcut may open
  KTube; tap **Always Allow**.
- **Safari and other apps:** Share › **Open in KTube**. If it isn't in the list,
  scroll to the end, tap **Edit Actions**, and add it to Favorites so it sits
  at the top.
- **Copied link:** run the shortcut from its widget, the Home Screen, Back Tap
  (Settings › Accessibility › Touch › Back Tap) or the Action button.

## Share it with others

Shortcuts can't be handed over as a plain file: iOS imports only signed
shortcuts, and signing happens on an iPhone or Mac signed in to iCloud. Once
it's built, long-press the shortcut › **Share** › **Copy iCloud Link** and send
that link; whoever opens it gets the same shortcut (KTube must be installed).

## If it doesn't work

- **"Open in KTube" opens nothing:** check that KTube is installed and has been
  opened once since installing.
- **The video starts at the beginning, or a playlist opens as a single video:**
  the **URL Encode** step is missing or comes after the Text step.
- **KTube says it couldn't open the link:** the link isn't a YouTube page KTube
  knows (for example a YouTube Studio or account link).
