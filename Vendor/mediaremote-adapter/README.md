# MediaRemote Adapter

Rimwave includes the [upstream v0.9.1 release](https://github.com/ungive/mediaremote-adapter/releases/tag/v0.9.1) by Jonas van den Berg and contributors. See [LICENSE](LICENSE) for the BSD 3-Clause terms.

- Commit `ca788dc4375c50433e64c7891a8002eda2018a3d`
- [GitHub source archive](https://github.com/ungive/mediaremote-adapter/archive/refs/tags/v0.9.1.tar.gz)
- Downloaded archive SHA-256 `f8f5e10fe179740d33fe5f70742e8fd042a2879241877e750be6c74c13a0e385`

The unmodified subset consists of the license, Perl entry point, public headers, Objective-C framework sources under `src/adapter`, `src/private`, and `src/utility`, and the shared `src/test/NowPlayingTest.h` header. The upstream test client is omitted.

[Rimwave's build script](../../Scripts/build-adapter.sh) compiles the framework locally using Apple's Command Line Tools. It places the framework, Perl script, and license in the app bundle. This integration relies on Apple's private MediaRemote framework and the system Perl interpreter. Future macOS changes may affect compatibility.
