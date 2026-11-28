# PlayLink

A personal PlayStation Remote Play client for iPhone, written in Swift and SwiftUI.

PlayLink streams games from a PS5 or PS4 to an iPhone, with on-device frame generation and upscaling powered by Apple's low-latency VideoToolbox effects.

## Planned features

- PS5 and PS4 Remote Play over home Wi-Fi and the internet
- Frame generation (e.g. 60 → 120 fps on ProMotion displays)
- Real-time upscaling
- DualSense and DualShock controller support
- Performance overlay (latency, frame rate, bitrate)

## Status

Early development. Pairing, home-network streaming (video, audio, controller) and wake from rest mode are implemented and in testing. Frame generation, upscaling and internet play are next.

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
