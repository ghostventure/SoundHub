# SoundHub for Mac — User Guide

**Current release: 1.1.0 (Build 1) | macOS 13+ | Intel and Apple silicon**

SoundHub brings together a community music catalog and your SoundCloud account. You can browse and play SoundCloud music, manage your own SoundCloud library, and use SoundHub community features when a SoundHub service is available.

SoundHub for Mac is made by Black Lion Studios: [soundhub-blsdesktop.web.app](https://soundhub-blsdesktop.web.app)

## Before you start

- SoundHub requires macOS 13 or later and runs on Intel and Apple silicon Macs.
- You do not need to change macOS settings or grant SoundHub blanket permissions just to open and use it. When you choose a file to upload or a place to save a download, macOS gives SoundHub access to that selection.
- SoundCloud and remote SoundHub features need an internet connection. Local playlists and other locally saved information remain on this Mac.
- SoundCloud connection is optional. You can open the app and explore its available SoundHub catalog without signing in to SoundCloud.
- The installer may ask for an administrator password when it installs or updates SoundHub in `/Applications`. That authorizes the install; it is not a permission SoundHub needs every time it runs.

## Download and install

From the Mac download card on the SoundHub website, download the [macOS Installation Manager](https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip) ZIP. Its [SHA-256 checksum](https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip.sha256) is posted beside the download. Open the ZIP and launch **SoundHub Installer**. The manager downloads the latest stable SoundHub disk image from the official release and checks its SHA-256 digest before offering **Install** or **Later**. Choose **Install** to continue. Keep SoundHub closed during an update.

The manager opens SoundHub after installation. Both the current manager and app are ad-hoc signed and not notarized by Apple. The installer does not turn off macOS security checks. If macOS blocks an open, follow the site's [security information](https://soundhub-by-black-lion-studios.web.app/security.html); only install a copy obtained from the official SoundHub website.

## Check for updates

When SoundHub opens, it checks GitHub for a newer stable Mac release. It checks at most once every 24 hours and does not interrupt startup if GitHub is unavailable. If an update is available, SoundHub shows a popup with **Accept** and **Decline**. **Decline** dismisses that version. **Accept** opens the official installer download; open the ZIP, launch **SoundHub Installer**, and follow its prompts. The manager verifies the release and asks before installing. Quit SoundHub before choosing **Install** in the manager.

## First launch

The first launch for a terms version shows a Terms and Privacy screen. Review the notice, then check both boxes and choose **Agree and continue** to use the app. SoundHub saves a PDF receipt at `~/Documents/SoundHub Legal Notices.pdf`. You can review the notice or export another receipt from **Profile → Legal & privacy**.

SoundHub opens on **Home**. The sidebar takes you to the main areas:

- **Home** — the SoundHub catalog, search, sorting, and song actions.
- **SoundCloud** — your SoundCloud uploads, likes, recent listening, playlists, and public-track search.
- **Song Tree** — the parent song and its branches, when that catalog information is available.
- **MyHub** — your SoundHub songs, branches, favorites, and votes when signed in to a SoundHub account.
- **Create** — make a SoundHub song or branch.
- **Profile** — SoundCloud connection, your SoundHub profile, and legal/privacy details.

## Browse the SoundHub catalog

On **Home**, search the SoundHub catalog and change the sort order to find songs. Results load in pages; use **Load more** when it appears. Select a song to see its details and available actions. Depending on whether you are signed in and whether the song has playable audio, actions can include playing it, voting, favoriting, sharing it, or starting a branch.

Open **Song Tree** to follow how a song and its branches are related. Select a version in the tree to view or play it when audio is available. You can drag to pan around the tree and use pinch or the zoom controls to change the view.

**MyHub** shows your account’s songs, branches, favorites, and votes when a SoundHub account is connected. Local preview information can be shown while signed out, but it stays on this Mac.

## Connect SoundCloud

SoundCloud setup uses your own SoundCloud developer app. SoundHub does not ask for your SoundCloud password.

1. Open **Profile** from the sidebar (or press **⌘,**).
2. In **SoundCloud connection**, enter the Client ID and Client Secret from [SoundCloud developer apps](https://soundcloud.com/you/apps).
3. In your SoundCloud app settings, add this exact Redirect URI:

   `http://127.0.0.1:49832/callback`

4. In SoundHub, choose **Save SoundCloud credentials**, then **Connect SoundCloud**. A browser window opens so you can authorize your SoundCloud account.
5. After authorization, SoundHub asks whether to save your session for auto-login on this Mac. Turn it on if you want SoundHub to reconnect when it opens. You can change this later in Profile.

SoundHub stores the Client ID on this Mac. The Client Secret and an optional saved session are stored in macOS Keychain. If you leave auto-login off, you may need to authorize SoundCloud again after quitting SoundHub.

## Use the SoundCloud library

Open **SoundCloud** in the sidebar. The library has these sections:

- **Uploads** — tracks uploaded by the connected account.
- **Explore** — search SoundCloud’s public tracks. Type a search, then load more results to continue through the matches.
- **Likes** — tracks liked by the connected account.
- **Recently Played** — SoundCloud recent history and listening history saved by SoundHub on this Mac.
- **Playlists** — playlists you create in SoundHub. These are local SoundHub playlists and do not edit playlists on SoundCloud.

Search and filter controls depend on the selected section. Explore searches SoundCloud; in the other sections, search filters the tracks already in that list. Use **Sort** to change the order, and **Filter** to narrow results by genre, visibility, or duration. **Refresh** reloads the current collection. **Load more** appears when more results are available.

Choose a track’s information button to see details such as its artwork, artist, genre, description, visibility, and SoundCloud link. Public tracks may also offer **Create SoundHub song** when SoundHub community features are available.

## Play music and use the queue

- Choose **Play** on a track to start playback in SoundHub.
- Choose **Add to queue** to play it after the current track.
- Use the player bar to pause or resume, skip tracks, seek, adjust volume, shuffle, and repeat.
- Select multiple tracks to queue them in selection order. SoundHub resolves each track and shows progress or any failures.
- Open the queue to play or remove a queued track, clear upcoming tracks, or drag tracks to reorder them. Drag reordering is available when shuffle is off.
- Supported Mac media controls can pause, resume, skip, and seek.
- Choose **SoundCloud** beside the player to open the original track on SoundCloud.

Some SoundCloud tracks cannot be played in another app because of the owner’s settings, regional restrictions, or SoundCloud playback rules. If a track cannot play, use its SoundCloud link to open it there.

### Make a personal playlist

Open **SoundCloud → Playlists** to create a playlist. Add tracks from Uploads, then open the playlist to play it, queue all of it, or select individual tracks to queue. You can reorder or remove tracks, pin a playlist, or duplicate it. Playlist details are stored on this Mac; SoundHub does not copy the audio files or change your SoundCloud playlists.

## Upload or edit a SoundCloud track

You must be connected to SoundCloud. Choose **Upload track** from the SoundCloud page or the File menu, then:

1. Select an audio file.
2. Enter the track title and any artist, genre, or description details you want to include.
3. Optionally select a JPG or PNG cover image up to 2 MB.
4. Choose whether the track should be public or private, review the details, and start the upload.

SoundHub shows upload progress. Large audio files are sent from disk rather than copied into a second full-size upload buffer. To edit a track, open **Uploads** and choose the pencil button on one of your tracks. SoundCloud decides which upload and edit actions are available to your account and registered app.

## SoundHub community features

SoundHub community features are separate from SoundCloud. They use a SoundHub service and SoundHub account; connecting SoundCloud does not sign you in to SoundHub.

When a SoundHub service is configured for this installation, you can browse its catalog, view song branches, and sign in or create an account from **MyHub**. Signing in enables account features such as syncing your songs, branches, favorites, and votes, and creating or branching community songs. Profile details can be saved locally while signed out and synced to your SoundHub account while signed in.

Some installations may not have a SoundHub community service configured. In that case, community account actions are unavailable; SoundCloud browsing, uploads, playlists, and playback still work independently. Local preview content and profile information stay on this Mac and do not publish or sync to a community account.

### Create a SoundHub song or branch

Use **Create** or the File menu to start a new song. To make a branch, first select a song in the catalog or Song Tree and choose its branch action. Fill in the title and the available song details, then save. Creating community content requires the SoundHub service and a signed-in SoundHub account. Local preview actions remain on this Mac.

You can also start a SoundHub song from a **public** SoundCloud track by choosing **Create SoundHub song** in the track’s actions or details. SoundHub carries over available artist, genre, description, and the public SoundCloud link. Review the suggested title before saving. Private SoundCloud tracks are not imported.

## Profile, downloads, and local files

Profile includes your SoundCloud connection and SoundHub profile. You can set a display name, contact email, artist bio, location, and HTTPS website. Contact email is not shown in the public profile preview. While signed out, profile details stay on this Mac; when signed in, they can sync to your SoundHub account.

When SoundCloud is connected, Profile shows the connected account and avatar. You can use the SoundCloud image for your SoundHub profile or choose a different image. **Sign out** disconnects SoundCloud and clears its cached library and play history; your Client ID and Client Secret remain saved on this Mac.

To download audio for a selected SoundHub song, use **Download selected song audio** from the File menu (or press **⇧⌘E**). Choose where to save the file in the macOS save dialog. A SoundCloud permalink is a link to SoundCloud, not a downloadable audio file, so it is not treated as one by this command.

SoundHub keeps local app data under `~/Library/Application Support/SoundHub`. SoundCloud playlist information and SoundHub local preview data are stored on this Mac. Removing the app does not necessarily remove that data.

## Keyboard shortcuts

Press **⌘K** to open Quick Actions, type a page or task name, and press **Return** to run the first match.

| Shortcut | Action |
| --- | --- |
| ⌘K | Open Quick Actions |
| ⌘1 | Home |
| ⌘2 | SoundCloud |
| ⌘3 | Song Tree |
| ⌘4 | MyHub |
| ⌘5 | Create a SoundHub song |
| ⌘6 | Profile |
| ⌘F | Focus search |
| ⇧⌘P | Play or pause |
| ⌥⌘← / ⌥⌘→ | Previous / next track |
| ⌥⌘N | New SoundHub song |
| ⇧⌘N | New SoundCloud playlist |
| ⌘U | Upload a SoundCloud track |
| ⇧⌘E | Download selected song audio |
| ⇧⌘R | Refresh SoundCloud uploads |
| ⌘, | Open Profile / Settings |

The File menu also includes song and playlist creation, uploads, audio download, and SoundCloud refresh. The SoundHub app menu contains Profile, MyHub, SoundCloud, and account actions.

## Troubleshooting

- **SoundCloud callback or redirect error:** make sure the Redirect URI in your SoundCloud app exactly matches `http://127.0.0.1:49832/callback`.
- **SoundCloud sign-in or uploads stopped working:** reconnect from SoundHub. The SoundCloud session may have expired or been revoked.
- **No tracks appear:** check the connected SoundCloud username in Profile, refresh the selected section, and read any message shown in SoundHub.
- **A track will not play:** try opening it on SoundCloud. Some tracks cannot be streamed to another app.
- **Upload or edit is rejected:** confirm that the connected account owns the track and that SoundCloud allows the action for the account and app.
- **MyHub or community actions are unavailable:** those features need a configured SoundHub service; SoundCloud connection alone does not enable them.
- **Offline:** cached information may still be visible, but playback, SoundCloud changes, and remote SoundHub actions need a network connection.
