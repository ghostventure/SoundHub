# API integration phase

The SwiftUI app persists preview data locally and supports the versioned, authenticated SoundHub API in `app/nativeApiV2.js`. Configure the server origin in Profile; account sessions use an HttpOnly cookie. The app accepts HTTPS service URLs and localhost HTTP for development, rejects URL-embedded credentials/query/fragments, and blocks authenticated API redirects to another origin. Connecting checks `/readyz` before saving the service address, so a database-down or misconfigured endpoint is not silently stored as working.

## Existing SoundHub API

The native v2 API supports sign up/sign in/out, current user and profile updates, password changes with current-password verification, paged catalog and tree reads, MyHub collections, song/branch creation, favorites, and votes. A separate authenticated profile-metadata table stores contact email, artist bio, location, and HTTPS website fields without changing existing user rows. Member IDs and author details come from the server session. Existing web routes remain unchanged. The base URL is saved in macOS preferences; no production service origin is present in the repository.

Production setup requires `SESSION_SECRET` and `DATABASE_URL`; set `TRUST_PROXY=1` when TLS terminates at a reverse proxy. Sessions and authentication throttling use shared Sequelize-backed tables. The server waits for the database, session table, and rate-limit table to initialize before opening its listening port; initialization failure is logged and the process exits instead of serving requests in a partially ready state. JSON request bodies are capped at 256 KiB; oversized and malformed JSON requests receive bounded JSON errors. The server requires Node.js 20 or later. Legacy web routes still accept caller-supplied user IDs and must not be used for native writes. The Swift app must never connect directly to a database or bundle database/S3 credentials.

## Native media upload

The authenticated `POST /api/v2/uploads/sign` endpoint accepts `{kind, contentType, contentLength}` and returns a five-minute S3 presigned POST policy. The returned policy binds a server-generated key to the signed-in user, exact MIME type, and exact file size. Audio types are limited to 50 MiB; JPEG, PNG, and WebP profile images to 5 MiB. The client streams the multipart body from a permission-restricted temporary file instead of holding the full media file and a second multipart copy in memory. The storage upload uses an ephemeral session with cookies disabled; the SoundHub account cookie is sent to the configured backend, not the storage host. The client then saves `publicURL` through the song or profile API. No AWS credentials are sent to the client.

Configure `SOUNDHUB_S3_BUCKET`, `AWS_REGION` (or `AWS_DEFAULT_REGION`), and `SOUNDHUB_PUBLIC_MEDIA_BASE_URL`, plus AWS credentials through the runtime environment or an attached IAM role. For an S3-compatible service, set `SOUNDHUB_S3_ENDPOINT`; set `SOUNDHUB_S3_FORCE_PATH_STYLE=1` when its endpoint requires path-style bucket addressing. The bucket must permit the service role to sign/write these keys and the configured public media base must serve uploaded objects. No bucket credentials or production bucket are configured in this repository. The legacy `/s3` uploader remains separate and is not used by the native upload API.

## SoundCloud import

The SoundCloud page now supports connecting a personal SoundCloud account with OAuth authorization code + PKCE. Each user enters their own Client ID and Client Secret; the secret is stored in macOS Keychain. After the first successful login, the user chooses whether to save the OAuth session for automatic sign-in. With auto-login off, OAuth tokens stay in memory for the current app run and are requested again the next time it launches. The registered redirect URI must match `http://127.0.0.1:49832/callback`. After authorization, the app loads the user's `/me/tracks` library using linked pagination. This user authorization is required for account uploads; client-credentials tokens cannot access `/me` resources. The separate link resolver in `app/soundcloudResolver.js` still supports server-side client credentials for public track lookup and playback.

Explore queries the public `/tracks` endpoint with `q`, linked pagination, and the signed-in account token. Search input is debounced and results are deduplicated by SoundCloud track ID. Uploads can include optional `track[artwork_data]` in the same multipart request; the app accepts JPG/PNG cover images up to 2 MB and continues streaming the audio asset from disk.

## Native SoundCloud playback

The Mac player requests `/tracks/{track_urn}/streams` with the signed-in user's OAuth token, preferring AAC HLS at 160 kbps, then 96 kbps, with the MP3 preview as a fallback. SoundCloud may return an authenticated API URL rather than a CDN URL. For those links, SoundHub issues a bounded sequence of `HEAD` requests to validated SoundCloud API stream paths, captures the redirect without following it automatically, and passes only a validated HTTPS SoundCloud CDN URL to AVPlayer. The OAuth token is sent only to `api.soundcloud.com`; it is not handed to AVPlayer or a redirect destination. An HTTP 401 marks the SoundCloud session as requiring sign-in. This follows SoundCloud's [stream URL authentication guidance](https://github.com/soundcloud/api/issues/478).

Track playback runs in the native AVPlayer. Browser launches are limited to OAuth authorization and user-selected external links such as **Open on SoundCloud**; they are not part of audio playback.

## Current native interactions

- Discover full-catalog search with paged results, sort, song selection, voting, favorites, and branching.
- Song Tree displays the parent/child lineage and supports selecting a version.
- Song Tree renders an interactive graph with drag panning and pinch/button zoom. Selecting a playable version starts playback.
- MyHub sections show locally stored or remotely synced songs, branches, favorites, and votes.
- Create adds songs and branches locally or to an authenticated SoundHub account. Selected audio files are copied asynchronously into Application Support; for an authenticated account, the app uploads them through the signed v2 flow and attaches the returned public URL.
- Profile name, HTTPS image URL, and password can be updated locally or remotely after sign-in. A selected profile image is uploaded through the signed v2 flow.
- Profile contact email, artist bio, location, and website persist in the local SoundHub store when signed out or in the backend profile-metadata table when signed in. Contact email is not part of the public profile preview.
- Preview member actions persist on this Mac. Authenticated remote member actions use the v2 service and are not copied into the local preview store.
- Favorite and vote buttons update immediately while a request is in flight, then restore the previous state if the server rejects the change.
- Discover queries the full service catalog through searchable 24-song v2 pages, and Song Tree refreshes roots through v2 routes. Account sessions can be restored from the session cookie.
- My Music and Branches provide a save dialog for available local or HTTPS audio. SoundCloud permalinks are not treated as downloadable audio.
- When an HTTPS service URL is configured, song shares use its `/tree/<root>&<song>` website route, matching the legacy client. Local preview shares use `soundhub://tree/<root>&<song>`. The native app accepts both URL forms; opening HTTPS links directly in the app still requires an Associated Domains entitlement and matching `apple-app-site-association` file.
- The AVPlayer bar supports play/pause, previous/next, seek, elapsed/duration, and volume for available audio URLs.
- The File menu exposes native song and playlist creation, SoundCloud uploads, selected-song audio download, and SoundCloud library refresh. The SoundHub app menu links to Profile, MyHub, and SoundCloud account actions.
- SoundCloud library rows load lazily and support compact density, filter reset recovery, multi-select queueing, and whole-playlist playback or queueing. The queue supports drag reordering when shuffle is off.
- Public SoundCloud tracks can seed a new SoundHub song through the authenticated song-create route. Their permalink is retained as the source URL; private links are excluded.
