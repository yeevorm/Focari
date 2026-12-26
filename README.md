# Focari

Choose three priorities on your iPhone, start a focus timer, and capture a thought on your Apple Watch without picking up your phone. Review the recording on your iPhone when you’re ready to switch tasks.

[Download on the App Store](https://apps.apple.com/be/app/focari/id6840167605) · [Product page](https://yeevorm.com/en/products/focari) · [Privacy](https://yeevorm.com/en/products/focari/privacy)

This is the free iPhone and Apple Watch source edition. It includes both widgets. You can build it without a backend, API keys, or a purchase. The separate tablet and e-paper experiments are outside this repository.

## Run locally

1. Open `FocusCard.xcodeproj` in Xcode with the iOS 26.5 and watchOS 26 SDKs or newer. FocusCard is the project's original name.
2. Select **FocusCard**, choose a compatible iPhone simulator and run. Add a task under **Today** and start a short focus session.
3. For Watch features, pair a compatible watchOS simulator with the iPhone simulator and run **FocusCardWatch Watch App**. Check that pausing on one device updates the other. Test microphone capture, notifications and background transfers on paired hardware.
4. To run the test suite, choose **CaptureTests** and use **Product → Test** with an iPhone simulator.

### Signing a build for your own devices

Select your team in Signing & Capabilities. Replace `com.example.focari` throughout the project with your own unique prefix, preserving the suffixes. The Watch companion identifier must match the phone app. Register the corresponding App Group and enable it for both the phone app and its widget. Check that both entitlements and both Swift suite names use the same group.

The local deep links are `focari-dev://today` and `focari-dev://capture`. If you change the scheme, update both Info plists, both widgets and both URL handlers together.

## Data flow

- The phone stores tasks, focus history and captures locally. Its widget reads a small daily snapshot from the App Group.
- WatchConnectivity transfers session updates and recordings between paired devices. Delivery may wait until both devices are available.
- Transcription and translation use Apple frameworks. Language models may require a download. Availability varies by device and language.
- Calendar, Reminders, recording and notifications use system permissions. Sharing a capture sends it to the destination you choose.

## Where to start

| Directory | Contents |
| --- | --- |
| FocusCard | iPhone screens, tasks, sessions and language tools |
| CaptureShared | Audio, transfer and focus synchronization |
| FocusCardWatch Watch App | Wrist capture and timer controls |
| FocariWidgets and FocariWatchWidgets | Top Three widget and Quick Capture complication |
| CaptureTests | Migration, timer, inbox and delivery tests |

## License

The source code is available under the [MIT License](LICENSE). The Focari and YEEVORM names, app icon and branding are excluded. Use your own name, artwork and support details when distributing a modified app.
