# Soda 3.0-6.0 Feature Completion Ledger

Baseline: main a18dfee, build 152. This pass: build 153.
Status key: done = implemented in code; blocked = objective limit with honest in-app note, no fabricated data.

## 3.0
| Item | iOS | Android/Windows | Evidence |
|---|---|---|---|
| Discovery daily/new/similar/current-extension/explore/reasons/feedback/dedupe/cache/refresh/states | done (new-song, album/style explore, day cache, pull refresh, error state added) | done (new-song tab, current-extension tab, session cache, retry states added) | SodaGapFill.swift; flutter soda30.dart |
| Radio create/continuous/refill/context/feedback/skip/pause/network recovery/history/detail | done (context, network recovery, history added) | done (basis note, history added) | SodaGapFill.swift; soda30.dart |
| Mood list/detail/queue/switch/history/favorite/feedback/custom | done (switch, history, favorite, custom added) | done (detail page, queue actions, history, favorite, feedback added) | SodaGapFill.swift; soda30.dart |
| DNA preference/top artists/songs/albums/style/time/completion/repeat/feedback/range/updated/insufficient | done; genre blocked: source has no genre field, real scene/radio choices shown instead | done; era blocked: no era data, marked unknown | SodaGapFill.swift; soda30_pages.dart |
| Memories history/moments/month/year/detail/share/delete/privacy | done (year, detail, image share, delete, privacy added) | done (detail, share, delete, privacy added) | SodaGapFill.swift; soda30_pages.dart |
| Reports day/week/month/year/duration/counts/top/style/trend/share card/real image save-share | done (ranges, trend, save to album added; fabricated minute removed) | done (five ranges, real PNG save/share added) | SodaGapFill.swift; extra_pages.dart |
| Smart Library organize/category/favorite/playlists/recent/downloads/duplicates/suggestions/smart playlists/correction/refresh/manual/delete-restore | done (duplicate cleanup, suggestions, correction, undo delete added) | done (rule edit added) | SodaGapFill.swift; soda30_pages.dart |
| Audio Lab / Visualizer / EQ / AutoMix / smart playlist rules | done (compatibility check, fallback note, rule editor added) | done; Visualizer no PCM and Windows EQ ineffective are platform limits, labeled in app | Soda30LabViews*.swift; soda30_pages.dart |

## 4.0
| Item | Status | Evidence |
|---|---|---|
| 16 unified events incl. playlist_updated, download_completed, artist_followed, artist_unfollowed | done both platforms, wired to real actions | SodaIntelligence.swift; soda30.dart, main.dart |
| Event fields id/time/type/source/identity/context/version, idempotent | done (v2, v1 migrates) | SodaIntelligence.swift; soda30.dart |
| Unified identity, Live/cover/remaster/edit not merged, duration guard | done | SodaIntelligence.swift; soda30.dart |
| Unified playback context | done (play source + context on queueChanged/track_started) | Player.swift; main.dart |
| Shared Music Profile | done (follow/download weights included) | SodaIntelligence.swift; soda30.dart |
| Persistence/migration/backup/restore | done (events/feedback/mood/smart rules/radio history in backup, old backups import, preview) | Library.swift; main.dart |

## 5.0
Five tabs search/roam/Soda/library/mine done both platforms; Soda home dynamic strip added on iOS; roam cleaned; library and mine done; Mini global.

## 6.0
Cover Flow queue + library modes done; smart category and remembered category/position added both platforms. Artist/album/playlist detail, player, six distinct lyric layouts, Mini done both platforms. Windows sidebar/shortcuts and Android back behavior done.

## Verification
- Flutter 3.35.4 analyze: no issues. Non-golden tests: 187 passed (15 new). Golden skipped (CI font difference, pre-existing).
- iOS: no local Xcode, not compiled; 13 new pure-logic tests (176 total) await CI.
- Real device / real Windows: not verified in this pass.
