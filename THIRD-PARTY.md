# Third-party software

| Software | Used for | License |
|---|---|---|
| [x264](https://www.videolan.org/developers/x264.html) | Encoding H.264. Copied into the app from Homebrew. | GPL 2.0 or later |
| [SRT](https://github.com/Haivision/srt) | Sending to the bridge. Copied into the app from Homebrew. | MPL 2.0 |
| [OpenSSL](https://github.com/openssl/openssl) | Needed by SRT. Copied into the app from Homebrew. | Apache 2.0 |
| [Syphon](https://github.com/Syphon/Syphon-Framework) | Receiving Syphon. The client files are in `Sources/CSyphon`, with one import added to `SyphonPrivate.h`. | [BSD](Sources/CSyphon/LICENSE.txt) |
