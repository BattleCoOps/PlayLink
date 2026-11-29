# PlayLink

A PlayStation Remote Play client for iPhone, written in Swift and SwiftUI.

PlayLink streams games from a PS5 or PS4 to an iPhone, with on-device frame generation and upscaling powered by Apple's low-latency VideoToolbox effects.

## Features

- PS5 and PS4 Remote Play up to 1080p / 60 fps (H.264, HEVC, HEVC HDR)
- Frame generation (60 → 120 fps on ProMotion) and 2x upscaling, switchable during play
- Quality presets, custom bitrate up to 50 Mbps, unstable Wi-Fi mode
- Console search on the local network, PIN pairing, live console status, wake from rest mode
- Remote address per console for playing away from home over a VPN or forwarded ports
- DualSense adaptive triggers, light bar, touchpad, haptics and motion; DualShock 4, Xbox, MFi and Backbone controllers
- On-screen controller with touchpad and haptic feedback
- Performance overlay, screenshots, button remapping and shortcuts

## Status

Version 1.0. Each release is listed under [Releases](../../releases).

## Built with

- Swift / SwiftUI
- Apple VideoToolbox (`VTFrameProcessor`) for frame generation and upscaling
- [xtool](https://github.com/xtool-org/xtool) for building
- [chiaki-ng](https://github.com/streetpea/chiaki-ng) for the Remote Play protocol (AGPL-3.0)
- [nanopb](https://github.com/nanopb/nanopb), [Jerasure](https://github.com/streetpea/jerasure), [GF-Complete](https://github.com/streetpea/gf-complete) and [Mbed TLS](https://github.com/Mbed-TLS/mbedtls)

## License

PlayLink is licensed under the GNU Affero General Public License v3.0, the same license as chiaki-ng. See `LICENSE`, and `ThirdPartyLicenses/` for bundled components.

## Disclaimer

PlayLink is an unofficial project and is not affiliated with or endorsed by Sony Interactive Entertainment. PlayStation, PS4, PS5, DualShock and DualSense are trademarks of Sony Interactive Entertainment.
