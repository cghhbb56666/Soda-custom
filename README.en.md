<div align="center">

<img src="docs/icon.png" width="120" alt="Soda app icon">

# Soda

**A clean music player · iOS / Android / Windows**

No sign-in. Open it, search, play, and save your favorites.

[中文](README.md) · [Website](https://lauranthao.github.io/Soda/en/) · [Download latest](https://github.com/lauranthao/Soda/releases) · [Features](#features) · [Install](#install)

![iOS 16+](https://img.shields.io/badge/iOS-16.0%2B-black)
![Version](https://img.shields.io/badge/version-0.1.0%20build%20142-22b8cf)
![License](https://img.shields.io/badge/license-AGPL--3.0-blue)

</div>

## About

Soda is a cross-platform music player with iOS, Android, and Windows versions. It never asks you to register or sign in to any account: search the whole catalog, play, favorite, and download, all in one clean interface. Favorites and playlists are stored locally, with no cloud account involved.

## Player Styles

Six styles, switchable anytime in Settings → Appearance → Player Style. Lyrics and queue follow the same style, with every feature intact.

| Classic | Full-Screen Artwork | Poster |
| --- | --- | --- |
| <img src="docs/screenshots/classic-140.jpg" alt="Classic" width="220"> | <img src="docs/screenshots/fullscreen-140.jpg" alt="Full-Screen Artwork" width="220"> | <img src="docs/screenshots/poster-140.jpg" alt="Poster" width="220"> |

| Turntable | Vinyl | Frosted Glass |
| --- | --- | --- |
| <img src="docs/screenshots/turntable-140.jpg" alt="Turntable" width="220"> | <img src="docs/screenshots/vinyl-140.jpg" alt="Vinyl" width="220"> | <img src="docs/screenshots/glass-140.jpg" alt="Frosted Glass" width="220"> |

## Screens

| Search | Roam | Library | Settings |
| --- | --- | --- | --- |
| <img src="docs/screenshots/search-140.jpg" alt="Search" width="220"> | <img src="docs/screenshots/roam-140.jpg" alt="Roam" width="220"> | <img src="docs/screenshots/library-140.jpg" alt="Library" width="220"> | <img src="docs/screenshots/settings-140.jpg" alt="Settings" width="220"> |

| Liked | Recent | Downloads | Playlist Import |
| --- | --- | --- | --- |
| <img src="docs/screenshots/liked-140.jpg" alt="Liked" width="220"> | <img src="docs/screenshots/recent-140.jpg" alt="Recent" width="220"> | <img src="docs/screenshots/downloads-140.jpg" alt="Downloads" width="220"> | <img src="docs/screenshots/import-playlist-140.jpg" alt="Playlist Import" width="220"> |

| First Launch | Playlist | Offline | Ringtone |
| --- | --- | --- | --- |
| <img src="docs/screenshots/onboarding-140.jpg" alt="First Launch" width="220"> | <img src="docs/screenshots/playlist-140.jpg" alt="Playlist" width="220"> | <img src="docs/screenshots/offline-140.jpg" alt="Offline" width="220"> | <img src="docs/screenshots/ringtone-140.jpg" alt="Ringtone" width="220"> |

| Lyric Poster | Dark Search |  |  |
| --- | --- | --- |
| <img src="docs/screenshots/lyric-poster-140.jpg" alt="Lyric Poster" width="220"> | <img src="docs/screenshots/search-dark-140.jpg" alt="Dark Search" width="220"> |  |  |

## Six Lyric Layouts

| Classic | Karaoke | Poster |
| --- | --- | --- |
| <img src="docs/screenshots/lyrics-classic-140.jpg" alt="Classic lyrics" width="220"> | <img src="docs/screenshots/lyrics-karaoke-140.jpg" alt="Karaoke lyrics" width="220"> | <img src="docs/screenshots/lyrics-poster-140.jpg" alt="Poster lyrics" width="220"> |

| Turntable | Glass | Vinyl |
| --- | --- | --- |
| <img src="docs/screenshots/lyrics-turntable-140.jpg" alt="Turntable lyrics" width="220"> | <img src="docs/screenshots/lyrics-glass-140.jpg" alt="Glass lyrics" width="220"> | <img src="docs/screenshots/lyrics-vinyl-140.jpg" alt="Vinyl lyrics" width="220"> |

## Features

### Finding songs

- **Unified search**: one search box across the whole catalog, with songs, artists, albums, and playlists in separate sections.
- **Trending searches**: live trending terms on the search page, one tap to search; search history is kept and can be cleared anytime.
- **Artists and albums**: tap an artist name for the artist page; top songs appear first and the rest load in parallel. Save or download whole albums.
- **Roam**: recommendations based on your listening habits, so there is always something to play.

### Playing songs

- **Five quality tiers**: master, Hi-Res, lossless, high, and standard, switchable right in the player; if a tier is unavailable it steps down automatically and shows the real tier. Download quality is set separately.
- **Multi-line racing**: several lines resolve a song in parallel and the first one through plays; failures switch lines automatically, or switch manually in one tap.
- **AutoMix**: the next track is prepared ahead and cross-mixed at the end for continuous playback.
- **Lyrics**: line-synced, tap a line to seek; translation and romanization show when available; adjustable size; long-press to copy a line or make a lyric poster to share.
- **Effects**: equalizer with ten presets, optional volume leveling.
- **Animated artwork**: artwork and progress on the lock screen and Dynamic Island, with animated artwork support.
- **Twelve themes**: every theme has light and dark palettes, following the system or fixed, plus custom accent and background colors that apply instantly.
- **Car mode**: big artwork, big buttons, current lyric line, adapts to portrait and landscape.
- **Cover Flow**: open it from the player menu — a 3D perspective cover flow with reflections and a dynamic backdrop, inertial snapping, always in sync with playback, on all three platforms.
- **Sleep timer**: 15 minutes, 30 minutes, 1 hour, or stop after the current song.
- **Headphone and lock screen controls**: play/pause, previous/next, and favorite from the lock screen, Control Center, and headphones.

### Playlists and import

- **Liked songs**: local favorites, no account required.
- **Local playlists**: create, rename, change covers, batch download, edit the play queue.
- **One-tap import**: paste a share link to import a playlist; mainstream music service share links are supported, short links included.
- **Imported songs play too**: same-song matching across lines, with traditional/simplified conversion, artist aliases, and version suffixes handled; songs missing from the mainland catalog still have a fallback line.
- **Your data stays yours**: export playlist data as a backup file and merge-import it on a new phone without overwriting anything; a reminder appears if you have not backed up in a while.

### Downloads and local files

- **Downloads**: songs, whole albums, and whole playlists, with progress visible in song rows, the batch bar, and the downloads page; failure reasons are shown honestly.
- **Local audio import**: import mp3, flac, m4a, wav, and more from Files; they land in downloads and play directly, with missing artwork, lyrics, album, and artist info matched automatically.
- **Offline mode**: switches automatically with no network, showing only downloaded content without error popups.
- **Ringtone trimming**: pick a start point and length, preview, then export a ringtone file to the Files app.
- **Storage**: artwork cache, animated artwork cache, and downloads are counted separately and can be cleared individually.

### Listening history

- **Listening report**: local play counts and time, shareable as an image.
- **Weekly report**: a summary of last week's listening every Monday, switchable in settings.
- **Recently played**: updates in real time, and playback position is restored after relaunch.

### Themes

Twelve themes, each with light and dark palettes, following the system or fixed, plus custom colors.

| Themes (light) | Themes (dark) |
| --- | --- |
| <img src="docs/screenshots/themes-140.jpg" alt="Themes light" width="220"> | <img src="docs/screenshots/themes-dark-140.jpg" alt="Themes dark" width="220"> |

## Interface

- The tab bar and mini player collapse as you scroll; the mini player shows progress and hides when nothing is playing.
- Settings are grouped, collapsible, and icon-labeled; the whole app adapts to different screen sizes in portrait and landscape.
- Dark mode follows the system.

### Line configuration updates

Tap Update Line Configuration in settings to pull the latest line configuration and check the latency of all seven lines, no reinstall needed. Matching tolerance and racing parameters arrive with the configuration.

## Android and Windows versions

Soda also ships Android and Windows versions with the same features, interface, and themes as iOS. The code lives in [`flutter/`](flutter/).

| Platform | Package | Install |
| --- | --- | --- |
| iOS | `Soda-0.1.0-build142.ipa` | TrollStore, or sign with a self-signing tool |
| Android | `Soda-android.apk` | Install the APK directly |
| Windows | `Soda-windows.zip` | Unzip and run the app inside |

All three packages are in the latest [GitHub Release](https://github.com/lauranthao/Soda/releases), with download buttons on the website too.

## Install

Get the latest build for your platform from [GitHub Releases](https://github.com/lauranthao/Soda/releases) or the [website](https://lauranthao.github.io/Soda/en/):

- **iOS**: download the IPA and install directly with TrollStore, or sign it with your own tool first; when signing, keep the app extensions so lock screen and Dynamic Island features keep working. Requires iOS 16.0 or later.
- **Android**: download `Soda-android.apk` and install it directly.
- **Windows**: download `Soda-windows.zip`, unzip, and run the app inside.

No sign-in on first launch — search for a song and play. Install updates over the old version; favorites, playlists, and downloads are kept.

## Contributors

- HAo Studio

## License

This project is open source under the [AGPL-3.0](LICENSE) license.
