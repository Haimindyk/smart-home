# Apple Watch and iPhone activity import

Research checked against Apple documentation on 2026-11-15. The production app is a
web/PWA app. The first native SwiftUI/HealthKit companion is implemented under
`ios/`; see [the native build and validation guide](../ios/README.md). Device
HealthKit validation and distribution are not yet complete.

- Manual, free path: Health on iPhone → profile → Export All Health Data. Apple
  exports health/fitness data as XML. A browser importer can read the selected
  file locally, extract workouts only, preview a chosen date range and save after
  confirmation. It must not upload the whole health archive or medical records.
- Automatic path: an iOS companion using HealthKit, explicit read permissions,
  HKWorkout queries and incremental sync. This requires a native component;
  Safari/PWA does not obtain access by requesting a web permission.
- Start with workout type, start/end, duration, measured energy/distance and
  source. Treat Apple Watch and iPhone records as potentially overlapping;
  deduplicate by source UUID and do not infer strength sets/reps or double-count
  calories against an existing app workout. Retain original units and timezone.
- Neither an Apple subscription nor an AI model is needed for the manual XML
  importer. Native development/distribution is a separate implementation and
  account/cost decision; do not promise free App Store distribution.

Sources:
- https://support.apple.com/guide/iphone/share-your-health-data-iph5ede58c3d/ios
- https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data
- https://developer.apple.com/documentation/Xcode/configuring-healthkit-access

## Daily summaries for the activity screen and the coach (2026-12)

The iPhone app also reads, with the person's HealthKit read permission, daily
summaries for the last 30 days: steps, active and resting energy, exercise
minutes, walking/running distance, flights, heart rate (resting, average, min,
max, walking average), HRV (SDNN), respiratory rate, blood oxygen, VO₂max and
sleep (asleep, in bed, deep/REM/core, awake; overlapping phone/watch samples are
merged, a night counts on the day the person woke up).

- Only per-day numbers are uploaded, through `upsert_health_daily_metrics()`,
  which keeps known keys within plausible ranges and drops anything else; raw
  samples never leave the phone. Rows are owner-only (`health_daily_metrics`)
  and are removed with "delete all".
- The coach receives the last 14 days and 7-day averages only when the person
  shares their diary with it, and is instructed to compare with the person's
  own recent values and not to diagnose.
- Nothing is written to Apple Health.
