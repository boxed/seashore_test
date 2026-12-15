module Audio exposing
    ( Note
    , baseGain
    , clipLength
    , dbToGain
    , encodeClip
    , normalize
    , referenceTone
    , tone
    , withGain
    , withHarmonics
    )

{-| Notes are synthesized in JavaScript (Web Audio) from these descriptions.
Times are in seconds, relative to the start of the clip.
-}

import Json.Encode as E


type alias Note =
    { start : Float
    , duration : Float
    , freq : Float
    , gain : Float
    , harmonics : List Float
    , attack : Float
    , release : Float
    }


{-| A pure tone at the base level.
-}
tone : Float -> Float -> Float -> Note
tone start duration freq =
    { start = start
    , duration = duration
    , freq = freq
    , gain = baseGain
    , harmonics = [ 1 ]
    , attack = 0.015
    , release = 0.015
    }


withGain : Float -> Note -> Note
withGain gain note =
    { note | gain = gain }


withHarmonics : List Float -> Note -> Note
withHarmonics harmonics note =
    { note | harmonics = harmonics }


baseGain : Float
baseGain =
    dbToGain -20


dbToGain : Float -> Float
dbToGain db =
    10 ^ (db / 20)


{-| Scale harmonic amplitudes to unit power, so tones with different spectra
have the same overall level as a pure tone.
-}
normalize : List Float -> List Float
normalize amps =
    let
        power =
            List.sum (List.map (\a -> a * a) amps)
    in
    if power <= 0 then
        amps

    else
        List.map (\a -> a / sqrt power) amps


clipLength : List Note -> Float
clipLength =
    List.foldl (\n m -> max m (n.start + n.duration)) 0


referenceTone : List Note
referenceTone =
    [ tone 0 1.5 500 ]


{-| `cue` is the time in the clip at which JavaScript reports back that
answers may be given; `parts` are the times at which it reports that the
next part of the clip has started.
-}
encodeClip : Int -> Float -> List Float -> List Note -> E.Value
encodeClip id cue parts notes =
    E.object
        [ ( "id", E.int id )
        , ( "cue", E.float cue )
        , ( "parts", E.list E.float parts )
        , ( "notes", E.list encodeNote notes )
        ]


encodeNote : Note -> E.Value
encodeNote n =
    E.object
        [ ( "start", E.float n.start )
        , ( "duration", E.float n.duration )
        , ( "freq", E.float n.freq )
        , ( "gain", E.float n.gain )
        , ( "harmonics", E.list E.float n.harmonics )
        , ( "attack", E.float n.attack )
        , ( "release", E.float n.release )
        ]
