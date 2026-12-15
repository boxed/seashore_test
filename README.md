# The Seashore Test

A browser version of Carl Seashore's *Measures of Musical Talents* (1919, revised 1939): six listening tests of pitch, loudness, rhythm, time, timbre and tonal memory. Tones are synthesized with Web Audio, so the items approximate the original recordings rather than reproduce them.

There are two versions:

- **Classic** follows Seashore's format: a fixed list of items per test, from easy to very hard, scored as the number right.
- **Threshold** measures the same capacities with an adaptive staircase and reports the smallest difference you can reliably hear, in Hz, dB or milliseconds. Two right answers in a row make the next item harder and a miss makes it easier (two-down, one-up; Levitt, 1971), so the level settles where about 71% of answers are right. The threshold is the average of the levels at which the track turned around, leaving out the first two turns. Rhythm and timbre use redesigned items here: whether the last click of a steady beat came early or late, and which of three tones is the odd one out.

## Development

The app is written in Elm (`src/`); `audio.js` plays the tones. `Battery.elm` defines the tests and their items, `Staircase.elm` the adaptive procedure.

    make          # build elm.js
    make serve    # serve on http://localhost:8000

`elm.js` is committed so GitHub Pages can serve the site without a build step. Rebuild it before committing changes to `src/`.
