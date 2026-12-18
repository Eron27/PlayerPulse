# PlayerPulse

PlayerPulse is a native iPhone and Apple Watch app for football training and match analysis. Start a session on the watch, then review the workout on iPhone, from overall training load to individual sprints.

## Features

- **Record on Apple Watch.** Track time, heart rate, distance and speed, and capture GPS routes when location data is available.
- **Review on iPhone.** Explore heatmaps, sprint analyses and speed traces. Replay the route and metrics on a shared timeline or compare two sessions.
- **Follow your training over time.** Review workload, add perceived effort and see explanations of how individual metrics are calculated.

## How it works

The iPhone and watch apps use Swift and SwiftUI. HealthKit stores workouts and their routes. WatchConnectivity transfers information such as perceived effort and match timelines. The iPhone app uses local stores for its supplementary session data and calculates analyses from the available workouts.

| Directory | Contents |
| --- | --- |
| [PlayerPulse](PlayerPulse/) | iPhone dashboard, session history, analysis and replay |
| [PlayerPulse Watch App](PlayerPulse%20Watch%20App/) | Workout controls, sensor recording and watch-to-phone transfer |
| [Shared](Shared/) | Shared session models, metric logic and localization |

More detail is available in the [architecture notes](ARCHITECTURE.md).

## Run from source

1. Open [PlayerPulse.xcodeproj](PlayerPulse.xcodeproj/) in Xcode with the iOS 27 and watchOS 27 SDKs. The app targets are set to iOS 27.0 and watchOS 27.0.
2. Select your development team in **Signing & Capabilities** for both app targets.
3. Use the **PlayerPulse** scheme for iPhone or **PlayerPulse Watch App** for Apple Watch. Pair the devices and grant the requested Health and location permissions to try workout recording and synchronization.

## Tests

Use **Product → Test** in Xcode with the iPhone or watch scheme. The repository has unit and UI tests for workout controls, data transfer, sprint detection, heatmaps and session replay.
