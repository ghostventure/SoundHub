# SoundHub for Mac — User Guide

SoundHub for Mac connects to your SoundCloud account so you can browse and play your music from one place. Your SoundCloud login and library work directly with SoundCloud. SoundHub stores your Client ID locally and keeps your Client Secret and optional saved session in macOS Keychain.

SoundHub by Black Lion Studios: [soundhub-blsdesktop.web.app](https://soundhub-blsdesktop.web.app)

## First-time setup

1. Open **Profile** and find **SoundCloud connection**.
2. Open [SoundCloud developer apps](https://soundcloud.com/you/apps) and copy the Client ID and Client Secret for your own SoundCloud app.
3. Paste both values into Profile. The Client Secret is saved in macOS Keychain.
4. Copy the callback URL shown in Profile and add it as a Redirect URI in your SoundCloud app settings:

   `http://127.0.0.1:49832/callback`

5. Choose **Connect SoundCloud**. SoundHub opens SoundCloud in your browser so you can authorize your account.
6. After authorization, choose whether SoundHub should save your session on this Mac for auto-login. You can change this in Profile later.

Each person uses their own SoundCloud app credentials. SoundHub does not ask for your SoundCloud password.

## Browse your music

Open **SoundCloud** in the sidebar. The segmented library control switches between:

- **Uploads** — tracks uploaded to the connected SoundCloud account.
- **Explore** — search SoundCloud's public track catalog and page through matching results.
- **Likes** — tracks liked on SoundCloud.
- **Recently Played** — SoundCloud’s recent history combined with tracks played in SoundHub. SoundCloud supplies up to 25 recent tracks; SoundHub keeps up to 50 local play-history entries.
- **Playlists** — personal playlists stored on this Mac. These playlists do not change your SoundCloud playlists.

Use **Explore** to search public SoundCloud tracks; results are debounced while you type and can be paged with **Load more results**. In your other sections, the search box filters the selected collection locally. The **Sort** menu supports newest, title, and duration. **Filter** narrows the list by genre, visibility, and duration. Use **Refresh** and **Load more** to update paged collections.

Select the information button on a track for artwork, artist, genre, duration, visibility, description, and its SoundCloud link. Public tracks also offer **Create SoundHub song** when a SoundHub server is configured. Uploads have an edit button and an **Add to playlist** menu.

## Play and organize tracks

- Select **Play** on a track to play its SoundCloud stream in SoundHub.
- Select **Add to queue** to put a track after the current item.
- Use the player bar for play/pause, next/previous, seeking, shuffle, and repeat.
- Select multiple tracks to add them to the queue in selection order. Track URLs are resolved one by one, with progress and failures shown.
- Open the queue control to play or remove queued tracks, clear upcoming tracks, or drag tracks into a new order when shuffle is off.
- Supported Mac media controls can also pause, resume, skip, and seek.
- Select **SoundCloud** beside the player to open the original track on SoundCloud.

SoundCloud does not provide an off-platform stream for every track. Some tracks may be unavailable because of their owner’s settings, regional restrictions, or SoundCloud playback rules. SoundHub shows an error and leaves the original SoundCloud link available when a stream cannot be played.

### Personal playlists

Create a playlist under **Playlists**, or add a track from **Uploads**. Open a playlist to play all tracks, add all tracks to the current queue, or select and queue some tracks. You can reorder or remove tracks, pin playlists, and duplicate them. Playlist metadata is saved in `~/Library/Application Support/SoundHub/soundcloud-playlists.json`; the app does not copy the audio file.

### Upload and edit

Use **Upload track** to choose an audio file, enter its title and optional artist, genre, and description, optionally attach JPG or PNG cover art up to 2 MB, choose public or private visibility, review the details, and watch upload progress. Large audio files are streamed from disk during upload. From **Uploads**, use the pencil button to edit an existing track’s details and visibility.

Upload and edit access depends on SoundCloud authorizing the registered app and the connected account. If SoundCloud rejects an action, check the message shown in the app and verify the account and app permissions in SoundCloud.

### Import a public track into SoundHub

Open a public SoundCloud track's action menu or track details and choose **Create SoundHub song**. SoundHub opens Create with the track's artist, genre, description, and permalink. It suggests a title that follows SoundHub's 3–15 character title rules; review or edit it before saving. The original SoundCloud title and artist are retained in the SoundHub description. SoundHub saves the SoundCloud permalink as the track source, so it does not copy or upload the audio file.

This action needs a configured SoundHub server and a signed-in SoundHub account. Private tracks are excluded because their SoundCloud URLs may contain access tokens and cannot be shared into the community catalog safely.

## Profile and account settings

Profile shows your SoundCloud avatar and username, Client ID, callback URL, connection status, and auto-login setting. SoundHub fetches your SoundCloud avatar automatically. Choose **Use SoundCloud image** to apply it to your SoundHub profile image, or select a custom image.

The SoundHub profile also remembers a contact email, artist bio, location, and HTTPS website. These fields stay in the local profile while signed out and sync to your SoundHub account while signed in. Contact email is not shown in the public profile preview.

On first launch for a terms version, SoundHub displays a required terms and privacy acknowledgment. Review the full disclosure before accepting. The app records the accepted version and time on this Mac and automatically saves the PDF consent receipt as `~/Documents/SoundHub Legal Notices.pdf`. You can review the current terms or export another receipt from **Profile → Legal & privacy**. The receipt is a local record of the acknowledgment; it is not a cryptographic signature or a server-side consent log. The detailed terms identify current publisher, privacy, copyright-reporting, and backend-information gaps that still need to be completed.

The **Sign out of SoundCloud** button signs the app out and clears its cached SoundCloud library and play history. Your Client ID and Client Secret remain on this Mac so you can connect again.

## Keyboard shortcuts

Press **⌘K** to open Quick Actions. Type a page or task name to filter the available actions, then press **Return** to run the first match. Actions that need a connected SoundCloud account appear after you connect.

| Shortcut | Action |
| --- | --- |
| ⌘K | Open Quick Actions |
| ⌘1 | Home |
| ⌘2 | SoundCloud |
| ⌘3 | Song Tree |
| ⌘4 | MyHub |
| ⌘5 | Create |
| ⌘6 | Profile |
| ⌘F | Focus search |
| ⇧⌘P | Play or pause |
| ⌥⌘← / ⌥⌘→ | Previous / next track |
| ⌥⌘N | New SoundHub song |
| ⇧⌘N | New SoundCloud playlist |
| ⌘U | Upload a SoundCloud track |
| ⇧⌘E | Download selected song audio |
| ⇧⌘R | Refresh SoundCloud uploads |
| ⌘, | Open Settings… (Profile) |

The **File** menu includes song creation, playlist creation, uploads, audio download, and SoundCloud refresh. The **SoundHub** app menu includes Settings, MyHub, SoundCloud library, and SoundCloud connection actions.

## If something goes wrong

- **Callback or redirect error:** make sure the SoundCloud app’s Redirect URI exactly matches `http://127.0.0.1:49832/callback`.
- **Login or uploads stop working:** return to SoundCloud and sign in again. An expired or revoked session requires authorization again.
- **No tracks appear:** confirm the connected username in Profile, refresh the selected collection, and check the app’s error message.
- **A track will not play:** open it on SoundCloud. Some tracks do not expose a stream for playback in another app.
- **Uploads or edits are rejected:** check that the selected account owns the track and that SoundCloud permits the action for your app and account.
- **Offline:** cached metadata for uploads, likes, and recent tracks can be viewed when available; playback and SoundCloud changes need an internet connection.

## SoundHub community pages

Home’s SoundHub catalog, Song Tree, MyHub, and Create are separate SoundHub community features. They are not required to sign in to SoundCloud or view your SoundCloud account library. SoundCloud uploads, likes, playlists, and playback continue to use your connected SoundCloud account directly.
