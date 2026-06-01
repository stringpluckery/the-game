# Audio credits

All audio assets in this folder are licensed CC0 (public domain) unless
noted otherwise. No attribution required.

| File              | Source                                                                                       | License | Notes |
|-------------------|----------------------------------------------------------------------------------------------|---------|-------|
| `pistol_eleven.wav` | ElevenLabs generated, user-provided | — | 16-bit stereo 48 kHz, ~563 KB. Primary pistol sample. Raw-loaded (no .import) so first launch works. |
| `pistol_357.ogg`  | [BigSoundBank — Shot in .357 Magnum 9mm (s0438)](https://bigsoundbank.com/shot-in-357-magnum-9-mm-s0438.html) | CC0     | mono 44.1 kHz OGG Vorbis, ~52 KB. Fallback. |
| `pistol.wav`      | [OpenGameArt — Gunshots, "22 Pistol.wav"](https://opengameart.org/content/gunshots)          | CC0     | 16-bit stereo 96 kHz, ~818 KB. Kept as fallback. |
| `menu_music.wav`  | ElevenLabs generated, user-provided                                                          | —       | 16-bit stereo 48 kHz, ~5.7 MB / ~30s. Looped on pause. Hard hit on pause, 0.6s fade-out on resume. Bus = Master (bypasses tinnitus duck — menu is meta). |
| `ambient_music.wav` | ElevenLabs generated, user-provided ("dark horror background")                              | —       | 16-bit stereo 48 kHz, ~5.7 MB. Baseline in-game music bed. Plays continuously at -4 dB. Side-chained by gunfire (200ms attack → 2s hold → 3s release). Fast duck on pause. |
| `gore_death.wav`  | ElevenLabs generated, user-provided ("fleshy gory small")                                    | —       | 16-bit stereo 48 kHz, ~640 KB. One-shot on player death (`_trigger_death`). Slight pitch jitter per play. Bus = Master (bypasses tinnitus duck). |
| `leak_hiss_raw.wav` | ElevenLabs generated, user-provided ("soft continuous air hiss")                            | —       | 16-bit stereo 48 kHz, ~1.1 MB. Raw source — has hard edges that don't loop. Kept for reference. |
| `leak_hiss.wav`   | Above, post-processed by `tools/wav_loop_xfade.py` (200ms cosine tail/head xfade)            | —       | Loop-prepped version. Used per-leak via positional `AudioStreamPlayer3D` on the World bus (so it ducks with tinnitus like other ship sounds). |
