// Web Audio synthesis for the Elm app. Elm sends a clip (a list of notes with
// start times, durations, frequencies, linear gains and harmonic amplitudes);
// this plays it, reports back when it reaches the clip's cue (the moment
// answers may be given) and when it has finished.
(function () {
  "use strict";

  const LEAD = 0.1; // seconds between scheduling and the first note
  let ctx = null;
  let active = [];
  const waves = new Map();

  function context() {
    if (!ctx) {
      const Ctor = window.AudioContext || window.webkitAudioContext;
      ctx = new Ctor();
    }
    if (ctx.state === "suspended") ctx.resume();
    return ctx;
  }

  // Browsers only allow audio to start from a user gesture.
  ["pointerdown", "keydown", "touchend"].forEach((type) =>
    document.addEventListener(type, context, { capture: true, passive: true })
  );

  function periodicWave(c, harmonics) {
    const key = harmonics.join(",");
    let wave = waves.get(key);
    if (!wave) {
      const real = new Float32Array(harmonics.length + 1);
      const imag = new Float32Array(harmonics.length + 1);
      harmonics.forEach((a, i) => (imag[i + 1] = a));
      wave = c.createPeriodicWave(real, imag, { disableNormalization: true });
      waves.set(key, wave);
    }
    return wave;
  }

  function stopAll() {
    active.forEach((osc) => {
      try {
        osc.stop();
      } catch (e) {
        // already stopped
      }
    });
    active = [];
  }

  function playClip(clip, cue, done) {
    const c = context();
    stopAll();
    const t0 = c.currentTime + LEAD;
    let end = 0;
    clip.notes.forEach((n) => {
      const osc = c.createOscillator();
      osc.setPeriodicWave(periodicWave(c, n.harmonics));
      osc.frequency.value = n.freq;
      const env = c.createGain();
      const s = t0 + n.start;
      const e = s + n.duration;
      env.gain.value = 0;
      env.gain.setValueAtTime(0, s);
      env.gain.linearRampToValueAtTime(n.gain, s + n.attack);
      env.gain.setValueAtTime(n.gain, e - n.release);
      env.gain.linearRampToValueAtTime(0, e);
      osc.connect(env).connect(c.destination);
      osc.start(s);
      osc.stop(e + 0.02);
      active.push(osc);
      end = Math.max(end, n.start + n.duration);
    });
    window.setTimeout(cue, (LEAD + clip.cue) * 1000);
    window.setTimeout(done, (LEAD + end) * 1000 + 150);
  }

  window.SeashoreAudio = {
    attach(app) {
      app.ports.playClip.subscribe((clip) =>
        playClip(
          clip,
          () => app.ports.clipCue.send(clip.id),
          () => app.ports.clipEnded.send(clip.id)
        )
      );
      app.ports.stopAudio.subscribe(stopAll);
    },
  };
})();
