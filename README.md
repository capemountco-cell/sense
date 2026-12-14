# Sense

Native iPhone + Apple Watch app (SwiftUI, iOS 17+, watchOS 10+) that records heart rate in monitoring
sessions, flags stress responses and rapid rises in real time, and summarises how your body responds over time.

- **iPhone app**: Monitor (live heart rate, rolling average µ, change Δ, start/stop, symptoms, standing check),
  Sessions (history, chart, alerts, symptoms, notes, PDF/CSV export), Summary (weekly recovery overview and charts),
  Settings (reminders, thresholds, devices, cloud backup), guided breathing with a check-in afterwards.
- **Apple Watch app**: starts a session as a HealthKit mind-and-body workout for live heart rate, haptic alerts,
  “I stood up” marker, breathing; sends the finished session to the iPhone.
- **Widget**: Home Screen (small, medium) and Lock Screen (circular, rectangular, inline).
- **Bluetooth sensors**: any chest strap or arm band using the standard Heart Rate profile (0x180D).
- **Cloud backup** (optional): Supabase edge function `sense-sync` (`supabase/functions/sense-sync`); the app
  holds no API keys, only a random per-install secret.

## Layout

| Path | What |
| --- | --- |
| `Packages/SenseKit` | Pure-Swift logic: alert detection, standing (30 bpm / 10 min) check, live stats, BLE parsing, weekly summary, reminders, CSV. Unit-tested with `swift test`. |
| `Sense/` | iPhone app |
| `SenseWatch/` | Apple Watch app |
| `SenseWidgets/` | WidgetKit extension |
| `Shared/` | Theme, fonts (Figtree), shared assets and constants |
| `project.yml` | XcodeGen project definition |
| `.github/workflows/ios.yml` | CI: tests, unsigned Release build, `.ipa` artifact |

## Build

CI does everything on a macOS runner. Locally on a Mac:

```sh
brew install xcodegen
swift test --package-path Packages/SenseKit
xcodegen generate
open Sense.xcodeproj
```

Sense is a wellbeing tool, not a medical device. It measures heart rate only (no blood pressure) and does not diagnose.
