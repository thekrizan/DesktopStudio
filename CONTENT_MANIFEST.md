# Studio content manifest

`Resources/live-wallpapers.json` is Studio's current shared, versioned first-party content manifest. The app's Discover section and download validator consume the same records; a future website can consume this JSON format without copying catalogue metadata into a separate schema.

## Manifest v1.0.0 / schema 2

The document declares the stable manifest ID `studio.first-party.wallpapers`, schema version, semantic manifest version, and source policy. Each item includes:

- Stable catalogue ID and item version.
- Title, description, category, and tags.
- Creator, source page, direct media URL, license and attribution.
- Media type, preview/poster URL, dimensions, frame rate, duration, codec, and container compatibility.
- Estimated byte size, SHA-256, catalogue publication state, and audio-rights review status.

Items remain `catalogue-only`; URLs are not downloaded until the user chooses a download. The app validates schema and versions, unique IDs, approved HTTPS source/media hosts, MP4 container, AVFoundation compatibility declaration, media dimensions, size limits, and SHA-256 shape before exposing the source. Download separately enforces HTTP response/MIME/size, the trusted host, byte checksum, and AVFoundation inspection before import.

## Trust and publication

SHA-256 verifies that downloaded bytes match the manifest's pin. It does not authenticate who authored the manifest. The manifest ships as a bundled application resource; it is not separately signed, remotely refreshed, or accepted as an untrusted downloaded update. A future website/CDN distribution must add a signed manifest or another authenticated update channel before Studio trusts remote catalogue changes.

Catalogue fields document source-reported rights and known review state. They do not by themselves grant redistribution permission. The fourteen present records remain source listings; no video is bundled or installed. Their audio tracks have not been reviewed for content or rights. See [ASSET_CATALOGUE.md](ASSET_CATALOGUE.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The schema currently models the first-party video catalogue. Still images, Dynamic HEIC, interactive scenes, and community Scenes need type-specific versioned asset metadata before publication. Scene packages already use stable content IDs; their packages remain built into the app rather than being entries in a remote content manifest.
