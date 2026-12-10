# Vendored OpenJPH

- Upstream: https://github.com/aous72/OpenJPH
- Version: 0.33.0, commit 345a8bcd1c7a3908e3870797057277660a412073 (2026-11-01)
- License: BSD 2-Clause (`LICENSE`)

`openjph/src/core` holds the upstream library sources, unchanged and in their
original layout. Only the generic code path is vendored: the SSE, AVX, AVX-512,
WebAssembly, and VSX variants need per-file compiler flags that SwiftPM does not
allow for dependencies, so they are left out and `OJPH_DISABLE_SIMD` is
defined. OpenJPH has no NEON variant, so Apple silicon loses nothing.

`include/copenjph.h` and `copenjph.cpp` are DcmSwift's C interface to the
encoder, so that Swift does not need C++ interoperability.

To update, copy `src/core` from a new release without the SIMD-suffixed files
(`*_sse*.cpp`, `*_avx*.cpp`, `*_wasm.cpp`, `*_vsx.cpp`, `ojph_simd_vsx.h`,
`ojph_block_encoder_avx2_apple.h`), then update this file.

## Security

0.33.0 corrects CVE-2026-111151 (GHSA-5g7q-q9vm-h587), a heap out-of-bounds
write of the HT cleanup-pass decoder on one-row code-blocks, in
`ojph_codeblock.cpp` (upstream pull request 415, merged as the tag commit).
DcmSwift never calls that decoder. An upstream report of heap corruption in
the generic block encoder, the one these sources build, is still open
without a cause or a correction (upstream issue 273): HTJ2K therefore stays
disabled by default (`DICOMCapabilities.isHTJ2KEnabled`).

## Assertions

`Package.swift` defines `NDEBUG` for this target in release builds only, so
that a malformed codestream is refused with an error instead of failing an
`assert` and aborting the whole process. DcmSwift uses only the encoder, on pixels it has already
checked. Debug builds keep the
assertions, so tests and the crosscheck scripts still report a violated
invariant.
