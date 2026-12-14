# The Seashore Test

A browser version of Carl Seashore's *Measures of Musical Talents* (1919, revised 1939): six listening tests of pitch, loudness, rhythm, time, timbre and tonal memory. Tones are synthesized with Web Audio, so the items approximate the original recordings rather than reproduce them.

Each test gets harder as it goes and ends early once your answers are no better than guessing; skipped items are scored as guesses.

## Development

The app is written in Elm (`src/`); `audio.js` plays the tones.

    make          # build elm.js
    make serve    # serve on http://localhost:8000

`elm.js` is committed so GitHub Pages can serve the site without a build step. Rebuild it before committing changes to `src/`.
