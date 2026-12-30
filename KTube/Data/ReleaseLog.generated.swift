// Made by .github/scripts/release-log.py from .github/release-notes; don't edit by hand.

/** Every released version's notes (Markdown), newest first. */
let RELEASE_LOG: [(version: String, notes: String)] = [
    ("1.9.3", ####"""
Tapping the video that's already playing opens the player.

## Better

- **The video doesn't start over.** Tap the video in the mini player on Home, in the search results or in any other list, and its page opens while it goes on where it is. A paused one goes on from where you paused it. Before, KTube loaded it all over again.
- **Tapped in a playlist,** it goes on too, and the playlist's videos come after it.

## Install

Download **KTube.ipa** below. Cheap, and by far the easiest: **FlareStore**, https://flarestore.vip/r/evropiani (a few dollars for a whole year, no computer). Free: Sideloadly (Windows, Mac), AltStore or SideStore with your own Apple ID. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.9.2", ####"""
A tap on the video in iOS's own player opens KTube.

## New

- **Open on the video.** Coming back to KTube while a video plays shows its page, from the Lock Screen, the Dynamic Island or the Home Screen. A picture that started floating when you left goes back into the page; Picture in Picture you started with its button stays. Swipe the video down to browse. To have KTube open where you left it, turn off Settings → Playback → Open on the video.

## Fixed

- **Tapping what's playing on the Lock Screen, in the Dynamic Island or in Control Center did nothing.** Some stores install KTube under another ID than the one they sign it with, and iOS looked for an app that didn't exist. KTube now tells iOS where to find it.
- **A search link** shows its results even when a video's page is open.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.9.1", ####"""
Downloads that carry on when you leave KTube, and many fixes after a check of the whole app.

## Better

- **Downloads carry on without you.** Leave KTube or lock the phone, and iOS fetches the rest of a download in the background. What's there already is kept, so a download goes on where it was after a lost connection or a restart, instead of being lost. If you close KTube by swiping it away in the app switcher, iOS stops its downloads too; they go on the next time you open it.
- **Erase Everything erases everything.** Settings → Privacy → Erase Everything KTube Keeps now also removes subscribed channels and groups, saved playlists, unfinished downloads, linked TVs and the playback log. Your settings stay.
- **Your own playlists have their menu.** Open one of your YouTube playlists, and Remove Videos, Rename, Who Can See It and Delete Playlist are in its ••• menu.
- **Clips play when you tap them** in Downloads. Hold one to share it.
- **Lists go on after a bad connection.** When more videos, comments or notifications don't load, there's a button to try again. Before, the list just ended there.
- **Less of Google kept on the phone.** After signing in, KTube keeps only YouTube's part of the sign-in and removes the rest of Google's from its web view. The keys of linked TVs are in the iPhone's keychain now.

## Fixed

- **Downloaded videos have their real length.** They showed twice as long as they are, with nothing in the second half. The ones you have are put right the first time you open KTube, without downloading them again.
- A playlist goes on after a video you picked with Play Next.
- A paused video no longer starts by itself after a phone call.
- A like YouTube didn't take is taken back on screen, too.
- Some channel names were missing in lists.
- A quality picked by hand is only for that video, not for the next ones.
- After switching to another of your channels, Home and your playlists reload.
- Your library is kept safe if its file can't be read, with a copy to fall back on.
- Some broken links could close KTube.
- The privacy page names everything KTube talks to.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.9.0", ####"""
Sort your subscriptions into groups like Music or Tech, each with its own feed.

## New

- **Channel groups.** Put the channels you subscribe to into groups, as many as you like, and a channel can be in more than one. Under Subscriptions, the groups are in a row at the top: tap one to see only the new videos of its channels, newest first, or All for everything. Your groups are also on the You tab, one tap away.
  - **Make one** with **New group** at the top of Subscriptions: give it a name and tick its channels.
  - **From a channel's page**, tap **Add to group** beside Subscribed.
  - **Change one**: hold it for Edit and Delete. In Channels, drag groups into the order you want, and swipe a channel to the right to pick its groups.
  - Groups work with and without a YouTube account. YouTube has no groups of its own, so they stay on this phone. If you unsubscribe from a channel, it leaves the group's feed too. Shorts are left out.

## Better

- **Subscriptions without an account keep working when YouTube's feed server is down**, which happens for hours at a time. KTube then looks at the channels' own pages instead of showing nothing, and if it can't reach YouTube at all, it says so.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.8.5", ####"""
Brightness and volume by swiping in landscape full screen, and Home keeps its place after full screen.

## New

- **Brightness and volume.** In landscape full screen, swipe up or down on the left side of the video to change the brightness, and on the right side to change the volume. A small bar shows the level, and the volume buttons show it there too. Your own brightness comes back when you leave full screen or KTube. Swiping down in the middle of the video still leaves full screen. Shorts and upright full screen stay as they were.

## Fixed

- **Home after full screen.** Opening a video from further down Home, watching it in landscape full screen and then going back left Home showing its top. Now it stays where you were.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.8.3", ####"""
Jumping far ahead in a video carries on at the jump, and a playback log to send when something still doesn't play.

## Fixed

- **Jumps that went back.** Jumping far ahead, past what had loaded, could spin and then carry on where the video was before. Now the bar stays at the jump, and if nothing comes in for a few seconds KTube opens the video again right there, with fresh links from YouTube. It never goes back to where it was.
- **Shorts after a jump.** A Short that stops loading after a jump opens again at the jump.

## New

- **Playback log** in Settings → About KTube. It lists what playback did lately: which way each video and Short was opened, how long it took to start, jumps, and what failed. Copy it and send it when something doesn't play. It holds no addresses and nothing about your account.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.8.2", ####"""
Shorts and videos load more reliably and jump around faster.

## Fixed

- **Shorts that only spun.** Some Shorts never started and the spinner kept turning. KTube now plays videos and Shorts from YouTube's plain video files, through a playlist it makes on the phone, and uses YouTube's own stream only when that doesn't work. If a Short still isn't loading after a few seconds, KTube opens it another way, and if nothing works it says so, with a Try Again button, instead of spinning for ever.
- **Jumping ahead in a video.** Skipping to, say, minute 10 now fetches exactly that part of the video. If the video still doesn't go on after a jump, KTube opens it again from there, a size smaller if the connection is slow.
- **Faster Shorts.** The Short on screen loads first, with the connection to itself. The ones before and after it load once it plays.

## Changed

- Videos play in up to 1080p this way. Pick 1440p or 4K in the quality menu and KTube switches to YouTube's own stream for those sizes.
- AirPlay keeps using YouTube's own stream.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.8.1", ####"""
Pulling down for full screen keeps the phone upright.

## Changed

- **Full screen from the title stays upright.** Pulling down from a video's title and letting go now opens full screen without turning anything: the video goes across the screen, the phone stays upright, and the controls keep clear of the Dynamic Island and the home bar. Turning the phone itself sideways still turns the video, as before. The full screen button and swiping the video up work as they did.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.8.0", ####"""
Pull down for full screen, comments that scroll, and controls that get out of the way.

## New

- **Pull down for full screen.** On a video's page, pull down from the title and let go: the video goes full screen, turned sideways (an upright video fills the screen standing up). A round sign grows as you pull and turns orange, with a small tick, once you've pulled far enough. Let go before that and nothing happens.
- **What's new.** After each update, KTube shows once what the new version brings (and what came in any versions you skipped). Settings → About KTube → **What's new** opens it again.

## Better

- **Comments scroll without filling the screen.** Scrolling in the comments now scrolls the comments, and the panel stays the size it was. To make it fill the screen, pull up on its top (the title and the sort buttons). Pulling the top down still closes it. The description and the comments of Shorts work the same way.
- **The controls fade by themselves when a video starts.** When you open a video (not a Short), the controls now fade away a moment after it starts playing, instead of staying until you tapped them away. Tapping the video brings them back, and they fade again on their own, as before.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.7.1", ####"""
Pull down to refresh works again.

## Fixed

- **Pulling down refreshes.** Pulling down on Home (and on Subscriptions, channels, Notifications and the other lists) showed the spinner but left the list as it was: the refresh was cut off as soon as it started. It now loads for real, so pulling down on Home brings the same new videos as tapping Home again. If a refresh fails, KTube says so instead of doing nothing.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.7.0", ####"""
Skip between chapters, pick the quality from a menu, and a Home that doesn't show you the same videos again.

## New

- **Skip chapters.** When a video has chapters, the player shows the chapter you're in between two arrows: › jumps to the next chapter, ‹ goes back to the start of this one (or, in its first seconds, to the one before). Tap the chapter's name to see them all.
- **Quality is a menu.** In the player's settings, the Shorts menu and the download sheet, the quality is now one dropdown instead of a long list of sizes.
- **Add what you watch to your YouTube history** (Settings › Account, signed in only, off unless you turn it on). With it on, a video you watch for a few seconds goes into your YouTube history, with how far you got, so YouTube's recommendations on Home follow what you watch, as in its own app. The videos still play without your account.

## Better

- **Refreshing Home brings new videos all the way down.** A refresh used to put a few new videos on top and then the same ones as before. Now Home leaves out every video it showed you in the last three days and goes further into YouTube's feed to find ones you haven't seen, also as you scroll. If YouTube really has nothing new yet, Home says so.
- **You see Home refreshing.** Tapping Home again goes to the top and shows the loading cards straight away, then the new feed, instead of swapping the videos quietly later. If the refresh fails, the old feed stays.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.6.1", ####"""
The chat under live streams works again.

## Fixed

- **Live chat loads every time.** YouTube doesn't have comments under live streams, only the chat, and KTube often asked YouTube for the chat the wrong way and showed an error (400) where the messages should be. It now starts the chat the way youtube.com does, for live streams and for the chat replay of streams that have ended.

## New

- **Top chat or Live chat.** Tap the chat's name to pick, as in YouTube: Top chat leaves out what may be spam, Live chat shows every message.
- **When a stream has its chat turned off,** KTube says so where the chat would be, instead of showing nothing.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.6.0", ####"""
News about the K apps, shown right in KTube.

## New

- **Announcements.** Now and then KTube shows a short note when you open it, for example about a new K app to try or an update worth getting. Tap **Close** (or the note's button) and that note is gone for good; the next new one shows up without updating KTube. KTube looks for them at kultr.cc when it opens and when you come back to it. Offline, nothing shows.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.5", ####"""
Double-tap a Short to like it.

## New

- **Double-tap a Short to like it.** The like goes to your YouTube account, the same as the Like button (sign in under Settings › Account). Where your finger lands, one of five animations plays, picked at random each time: a thumbs up, a heart, confetti, a stream of hearts, or ripples. Keep tapping quickly for more. A double tap only ever likes: tap the Like button to take a like back. In clear screen, a double tap likes without bringing the buttons back.

## Changed

- **A single tap waits a moment (about a quarter of a second) before it pauses**, to tell it from a double tap.
- **A like or dislike that YouTube turns down is undone on the button** as well as reported.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.4", ####"""
Clear screen for Shorts: only the video, nothing over it.

## New

- **Clear screen in the Shorts menu (⋯).** The buttons, the channel and title, the shadow behind them, the progress line and the tab bar fade out, and the next Shorts you swipe to stay clear. Pause and everything fades back in; play again and it clears again. To leave clear screen, pause and pick **Show buttons** in the ⋯ menu. Subtitles you turned on stay.

## Changed

- **The shadow behind a Short's title reaches down to the progress line** and on under the tab bar, so there's no gap or hard edge above the bar any more.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.3", ####"""
The last row of a page scrolls up above the tab bar, and languages are dropdowns.

## Fixed

- **Scroll to the end of any page and the last row sits above the tab bar**, or above the mini player while one is open. Before, on pages like Settings › Playback, the last row stayed under the bar.

## Changed

- **Audio language and captions in the player's menu (and the Shorts menu) are dropdowns now.** Tap the language to pick another one from a menu, instead of scrolling past a long list.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.2", ####"""
Pages now end at the top bars too.

## Fixed

- **Nothing scrolls on behind the title bar or the status bar any more.** Pages with a title and a back button (Settings, channels, playlists, history and the rest) keep their title bar in the page's colour, and lists end below it. On Home, You and Downloads, the page ends below the status bar.
- **No soft fade at the ends of the lists**: they stop at the bars, top and bottom, as the bottom already did since 1.5.1.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.1", ####"""
Pages now end above the tab bar.

## Fixed

- **Nothing scrolls on behind the tab bar or the mini player any more.** On every page you scroll (Home, You, Downloads, Search, channels, playlists, Settings and the rest), the content ends where the bar begins, or above the mini player while a video plays in it. Shorts still run full screen under the bar, as before.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

KTube takes two App IDs (the app and its share button). In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.5.0", ####"""
KTube is now in the share sheet.

## Open in KTube

- **Share a YouTube link to KTube** from the YouTube app (Share › More), Safari, Messages or any other app: tap **KTube** in the share sheet and the video, Short, playlist or channel opens in KTube. Links inside shared text work too.
- If KTube isn't in the row of apps, scroll to the end, tap **More** and turn it on or add it to Favorites.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md

The share button is an app extension, which uses a second App ID. With a free Apple ID (three App IDs at a time), KTube now takes two. In Sideloadly, leave "Remove app extensions" off.
"""####),
    ("1.4.2", ####"""
Home and Shorts refresh with a tap on their tab, and a refresh brings something new.

## Refreshing

- **Tap Home or Shorts again** while you're on it: Home goes back to the top with a fresh feed, Shorts start over with new ones. (On a page opened from a tab, the first tap goes back to the tab's start, as before.)
- **A refresh shows something new.** What was at the top of the last load moves to the end. Signed in, the rest stays in YouTube's order.
- **For You** (signed out) picks other recent videos to go from each time and mixes the result, instead of building the same feed from the same history.
- **The topic chips** (Popular, Music, Gaming and so on) take two pages of results and mix them, since YouTube answers the same search the same way each time.
- **Shorts** leave out the ones you were already shown or watched; if that leaves too few, KTube follows YouTube's sequence further.
"""####),
    ("1.4.1", ####"""
Shorts' buttons are easier to hit.

## Fixed

- The buttons on a Short (Like, Dislike, Comments, Share, Download, More) only reacted to their drawn parts, so a tap on the see-through space around them paused the Short instead. Each button now takes the whole box around it, up to the next one, and taps anywhere in that column never pause the Short.
- The same for the channel name, the title and the sound line, and the search and back buttons at the top.
"""####),
    ("1.4.0", ####"""
Your YouTube account in KTube: write comments, edit playlists, notifications, switch channel. And channel posts, hashtags, voice search and Restricted Mode.

## Signed in

- **Comments.** Write a comment at the bottom of the comments, reply to a comment (a reply to a reply goes into the same thread), and like comments.
- **Your playlists.** On one of your playlists, ⋯ → Remove Videos, Rename, Who Can See It, or Delete Playlist. Watch Later and Liked videos can have videos removed.
- **Notifications.** A bell at the top of Home and You, with the number of new ones, opens your notifications; a tap opens the video or channel.
- **Switch channel** (Settings → Account) for brand accounts: KTube acts as the channel you pick.
- **Not Interested** and **Don't Recommend Channel** in the menus of the videos in your feed. The video leaves the feed.

## Browsing

- **Posts** tab on channels: text, pictures, polls and videos.
- **Hashtags.** #tags in titles, descriptions, comments and posts open the hashtag's page.
- **Voice search.** The microphone in the search bar. Recognition runs on the iPhone where it can.
- **Restricted Mode** (Settings → Feeds): YouTube leaves out what may be mature.
"""####),
    ("1.3.0", ####"""
The video player catches up with YouTube's: queue, sleep timer, end screens, cards, live chat, "most replayed", ambient mode and Watch on TV.

## Watching

- **Queue.** "Play Next" and "Add to Queue" in every video's menu while something plays. The queue shows on the watch page, plays before anything else, and can be cleared or trimmed.
- **Sleep timer** in the player's settings: in 5 to 90 minutes, or at the end of the video.
- **End screens.** The tiles a creator puts over the last seconds (videos, playlists, the channel) show where YouTube shows them, and open with a tap.
- **Info cards.** When a card comes up its line shows at the top right; a tap lists the video's cards. They're also in the player's settings.
- **"Most replayed"** shows above the seek bar while you scrub.
- **Live chat** under live streams, and the chat replay under streams that have ended, with Super Chats marked.
- **Ambient mode.** In the dark theme the picture's colours glow softly around the player. Settings → Playback.
- **Watch on TV.** Link YouTube on a TV with the code it shows under Settings → Link with TV code, and the video plays there from where it is. The TV stays linked for next time, with pause and play from the phone.

## Captions

- Captions translate into any of the listed languages, not only English.
- Caption size (small to huge) and the dark box behind them are in Settings → Playback.
"""####),
    ("1.2.0", ####"""
Shorts start sharp, play the moment you swipe, and get YouTube's Shorts menu. Dubbed videos play in their original language.

## Shorts

- **Sharp from the first second.** YouTube lists the 240p version of every video first, and the iPhone's player starts with the first one listed and works its way up, so Shorts were over before they got sharp. KTube now starts at the quality your setting asks for: 1080p on Wi-Fi, 720p on mobile data with the settings as they come. Your quality settings apply to Shorts too.
- **Instant swipes.** The next Short (the next two on Wi-Fi) and the one before are loaded in players of their own while you watch, so a swipe only presses play, and you see the next Short's picture while you swipe, not its thumbnail. The next Short starts as soon as your finger lifts.
- **The Shorts menu** (⋯ More, under Download): description, the other Shorts with the same sound, save to playlist, audio language, captions, playback speed, quality, "Go on to the next Short", Not interested and Don't recommend this channel (signed in), and Report.
- Tap a Short's title for its description; tap the ♫ line for the Shorts that use the same sound.
- **Captions on Shorts**, with the same setting as videos.
- **Auto-scroll:** turn on "Go on to the next Short" (in the menu or Settings → Playback) and a Short that ends moves on to the next.

## Videos

- **Dubbed videos play in their original language.** YouTube marks none of a dubbed video's languages as the default, so the iPhone played the dub in the phone's language (on a German iPhone, the German dub). KTube now plays the original, or the language you pick in Settings → Playback → Dubbed videos. The player's settings switch the language of a single video.
- **Save to playlist** in every video's menu: your YouTube playlists with a tick where the video is in already, and a new playlist. Signed out, KTube's own Watch Later.
- Videos start at your quality setting instead of blurry for the first seconds.
- With a fixed quality, upright videos now get that quality instead of a lower one.
- AirPlay keeps working: what goes to the TV uses YouTube's own link.
- KTube checks that YouTube will stream to it once every few minutes instead of before every video, so videos start a little sooner.
"""####),
    ("1.1.1", ####"""
KTube asks for videos as YouTube's Apple Vision Pro app, which YouTube still streams to without a proof-of-origin token.

## Fixed

- **Playback.** YouTube stopped giving its iPhone app's streams to KTube unless it sends a proof-of-origin token, so most videos and Shorts showed "There's no stream of this video this iPhone can play." KTube now asks for videos as YouTube's Apple Vision Pro app, which still gets HLS without a token: H.264 up to 1080p, VP9 up to 4K where the iPhone can decode it. When YouTube won't give that app a video, KTube asks as YouTube's iPhone apps instead.
- If YouTube still refuses a video's streams on your network, KTube now tells you so instead of failing in the player. Switching between Wi-Fi and mobile data can help.

## Good to know

YouTube decides per network and per video. On networks it doesn't trust (servers, some VPNs) it can refuse every app's streams. "Made for kids" videos aren't given to the Vision Pro app; KTube asks for them as YouTube's iPhone creator app.
"""####),
    ("1.1.0", ####"""
Shorts, Subscriptions under You, and clearer messages while YouTube holds back its streams.

## What's new

- **Shorts** in the bar, where Subscriptions was: YouTube's Shorts feed full screen, one Short per screen, swipe up for the next. Each one loops; tap to pause, press and hold for 2×, drag the line at the bottom to move through it. Like, dislike, comments, share and download are on the right, the channel and title at the bottom.
- A Short tapped anywhere else (a shelf in a feed, a search result, a shared link) opens the same full-screen player from that Short on. Swipe from the left edge or tap the arrow to close it.
- **Subscriptions** are on the You page now: your channels in a row, and their new videos one tap away.

## Fixed

- In the EU, youtube.com first shows Google's cookie page, so KTube had no visitor id. It now gets one from YouTube directly.
- When YouTube won't give KTube a video's streams, the player and downloads say so plainly instead of "There's no stream of this video this iPhone can play."

## Good to know

YouTube now gives the files of most videos only to apps that send a proof-of-origin token, which KTube doesn't make yet. Until it does, most videos and Shorts show that message; the ones YouTube still streams as HLS play natively as before.
"""####),
    ("1.0.0", ####"""
The first KTube: YouTube on iPhone and iPad, played natively, with no ads and no tracking.

## What's in it

- **Native playback** in Apple's player, with the streams YouTube gives its own iPhone app: Picture in Picture, AirPlay, background audio, lock screen controls.
- **No ads, no tracking.** Ads are never shown or played; no analytics; YouTube's watch and ad pings aren't sent; share links are cleaned. SponsorBlock skips sponsor reads.
- **Download** videos (MP4 up to 1080p) or their sound (M4A) for offline viewing, also to Photos and the Files app.
- **Clip** any part of a video, up to three minutes, into a video of its own.
- **YouTube's gestures:** swipe up for full screen and down to leave it, drag the player into the mini player and back, double-tap to skip, press and hold for 2×, pinch to fill, turn sideways for full screen.
- **Optional sign-in** on Google's own page for your feed, subscriptions, playlists, likes and Watch Later. Signed out, KTube makes your home feed on the phone.
- Comments, chapters, captions, playlists, search with filters, history and Watch Later on the phone, four app icons.

## Install

Download **KTube.ipa** below and install it with Sideloadly (Windows, Mac), AltStore or SideStore. Step by step: [docs/INSTALL.md](https://github.com/evropiani/KTube/blob/main/docs/INSTALL.md).

## Good to know

- No third-party YouTube app can promise Google won't notice it. KTube signs in through Google's own page in a Safari-identical view and talks to YouTube as youtube.com does, but if your account matters, use KTube signed out or with a second account.
- Age-restricted and members-only videos may not play.
"""####),
]
