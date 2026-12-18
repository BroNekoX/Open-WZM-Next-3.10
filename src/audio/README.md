# Embedded MW2023 hit/kill audio

`kf_mw2023_hit.s16` and `kf_mw2023_kill.s16` are signed 16-bit little-endian,
48 kHz, mono. They are the audio embedded into the harness by
`tools/clean_base.py` (`B64_INCLUDES`) and decoded at boot by
`src/js/snd_replace.js`; `src/native/cmodule/snd_out.c` plays them on a private
AAudio stream.

Provenance: `archive/killfeed/kf_mw2023_hit.flac` and `kf_mw2023_kill.flac`, via
the already converted float32 mono files in `reverse/engine/data/snd/`.
Processing used for the shipped files:

- hit: linear gain 2.2; kill: linear gain 2.4
- soft limiter: threshold 0.8, ceiling 1.5
- normalize the limited result to peak 0.98 and quantize to s16 (clamp to int16)

The gain/limiter was chosen in the 2026-12-15 device test to make the two
sounds louder than the original 0.7x float playback without hard clipping.

Why base64 in the harness: this project's package rule only replaces the
harness and the bootstrap page; the game APK assets stay byte-identical. The
base64 expansion is done at build time, not at runtime.
