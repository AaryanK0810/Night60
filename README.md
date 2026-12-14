# Night60 — Extended Night Mode Camera for iPhone 13

A personal iOS camera app built with SwiftUI, AVFoundation, and Metal that extends night exposures from the standard 30 seconds up to **60 seconds**.

## How It Works
Apple doesn't expose the stock Camera app's Night Mode API to third-party apps, and iPhone 13 camera hardware caps single-frame exposure at ~1.0 second. **Night60** achieves 1–60 second night photos using the same computational approach as astrophotography apps:
1. Locks focus, white balance, and per-frame shutter speed (~1.0s on iPhone 13) so every frame captures maximum light with minimal read noise.
2. Accumulates frames in **32-bit floating-point linear light** on the A15 Bionic GPU via Metal compute shaders (`StackingShaders.metal`).
3. Shows a live preview as the exposure builds up, applies smooth highlight roll-off, and saves the final 4K image to your Photos library.

## Features
- **1s – 60s Exposure Control**: Smooth slider + quick presets (`10s`, `30s`, `45s`, `60s`), plus tap-to-finish-early.
- **Two Capture Modes**:
  - **Night**: Linear-light frame averaging + Night Boost EV for bright, clean low-light & night sky photos.
  - **Light Trails**: Max-brightness stacking for star trails, car lights, and fireworks.
- **iPhone 13 Dual Lens Support**: Switch between `0.5x` (Ultra Wide) and `1x` (Wide).
- **Tripod / Stability Indicator**: Uses the gyroscope & accelerometer to let you know when the phone is steady.
- **Self-Timer (`Off` / `3s` / `5s`)**: Eliminates camera shake when pressing the shutter.
- **Pro Drawer**: Adjust Night Boost (`+0.0` to `+3.0 EV`) and toggle between Auto Night ISO and Manual ISO.

## Installing on Your iPhone 13
1. Install **Xcode** from the Mac App Store (free).
2. Open `Night60.xcodeproj` in Xcode.
3. Click the **Night60** project in the left sidebar → **Signing & Capabilities**.
4. Select your **Apple ID** under **Team** (a free personal Apple ID works; just change the Bundle Identifier if prompted, e.g. `com.yourname.Night60`).
5. Connect your **iPhone 13** via cable, select it as the run destination at the top of Xcode, and press **Cmd + R** (`Run`).
6. On your iPhone 13, if prompted on first launch, go to **Settings → General → VPN & Device Management** and trust your developer profile. (Also enable **Developer Mode** under **Settings → Privacy & Security → Developer Mode** if iOS asks.)

> **Note for free Apple IDs:** Apple expires personal-team builds after 7 days; just reconnect to Xcode and hit Run again to refresh for another 7 days.
