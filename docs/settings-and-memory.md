# Settings and memory: risk assessment

Cue remembers some things between launches and deliberately forgets others. The rule:
**remember a choice only when getting it wrong on the next launch is harmless and obvious.**
Anything that could hurt (loud audio), mislead (wrong speed or sync), or make a video look
broken is reset every launch, or kept per video only.

Risk levels: **Low** = harmless if it carries over. **Medium** = could surprise, so it is capped
or made an explicit setting. **High** = would make Cue seem broken or cause harm, so never carried over.

## What Cue remembers (session memory)

| Setting | Risk if carried over | Decision |
| --- | --- | --- |
| Volume | **Medium**: a 150 to 200% boost left on could blast the next video or damage speakers | Remembered (Settings > Audio), **capped at 100% on launch** |
| Equalizer (on/off, preset, bands, preamp) | Low: audible but visible in the Audio menu | Remembered (Settings > Audio, can be turned off) |
| Subtitle text size | Low: visible immediately | Remembered, clamped to 50 to 300% |
| Recent files | Low | Remembered (existing); can be cleared in Settings |
| Resume position per file | Low: shown with a "Start Over" button | Remembered (existing); can be turned off or cleared |

## What Cue forgets on purpose

| Setting | Risk if carried over | Decision |
| --- | --- | --- |
| Mute | **High**: next launch is silent and looks broken | Never remembered |
| Playback speed | **High**: every video plays at the wrong speed | Never remembered |
| Audio / subtitle delay | **High**: correct for one file, wrong for every other | Per video only |
| Aspect ratio, crop, zoom | **High**: distorts the next video | Per video only |
| Brightness, contrast, saturation, hue, gamma | **High**: next video looks broken | Per video only |
| Stereo mode (left/right/mono) | **High**: audio from one side only | Per video only |
| Loop, shuffle | **Medium**: a file that never ends, or a random next item | Per session only |
| Float on top | Medium | Not remembered as state; offered as an explicit default in Settings > General |

## Engine (VLC) settings

These are preferences the user sets on purpose, so they are always saved. The risk is not
"remembering" but **a bad value stopping the engine**. Mitigations:

- Every value comes from a fixed menu of values VLC accepts (verified against the VLC 4 source),
  never free text, except the custom per-file options below.
- If VLC refuses to start with the chosen settings, Cue starts it with defaults and says so,
  instead of failing to play anything.
- Custom per-file options are passed as **untrusted** media options, so VLC applies only options
  it marks safe (caching, languages and similar). Options that could write files or open network
  outputs are ignored.
- Options VLC can only take at startup are applied by restarting the playback engine from
  Settings; the current video resumes at the same position.
- Options removed in VLC 4 (`avcodec-hw`, `freetype-rel-fontsize`) are not used. Hardware
  decoding is controlled with `codec` and `dec-dev`; subtitle size uses the live API.

| Setting | VLC option | When it applies |
| --- | --- | --- |
| Preferred audio / subtitle language | `audio-language`, `sub-language` | Next file |
| Caching (network, local file, live, disc) | `network-caching`, `file-caching`, `live-caching`, `disc-caching` | Next file |
| Custom options | any option VLC marks safe | Next file |
| Keep pitch when changing speed | `audio-time-stretch` | Engine restart |
| ReplayGain | `audio-replay-gain-mode` | Engine restart |
| Auto-load subtitle files, matching | `sub-autodetect-file`, `sub-autodetect-fuzzy` | Engine restart |
| Subtitle font, colour, bold, outline, background, margin | `freetype-font`, `freetype-color`, `freetype-bold`, `freetype-outline-thickness`, `freetype-background-opacity`, `sub-margin` | Engine restart |
| Hardware decoding | `codec=avcodec,any` and `dec-dev=none` when off | Engine restart |
| Skip loop filter, decoder threads | `avcodec-skiploopfilter`, `avcodec-threads` | Engine restart |
| Reconnect dropped HTTP streams | `http-reconnect` | Engine restart |
