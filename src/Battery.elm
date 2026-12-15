module Battery exposing
    ( Choice
    , Info
    , Item
    , Mode(..)
    , Test
    , TestKind(..)
    , adaptiveItem
    , allKinds
    , generateAll
    , info
    , ladder
    , levelDetail
    , reference
    , showLevel
    , typicalSeconds
    )

{-| The six Seashore measures, in two forms.

`Classic` is modeled on the 1939 revision (Seashore, Lewis & Saetveit): a
fixed list of items per test, scored as the number right. Items are
synthesized rather than taken from the original recordings, so the parameters
below are approximations.

`Threshold` measures the same capacities with an adaptive staircase, and
reports the smallest difference the listener can reliably hear.

-}

import Array
import Audio exposing (Note, baseGain, dbToGain, normalize, tone, withGain, withHarmonics)
import Random exposing (Generator)
import Staircase exposing (Scale(..))


type Mode
    = Classic
    | Threshold


type TestKind
    = Pitch
    | Loudness
    | Rhythm
    | Time
    | Timbre
    | TonalMemory


allKinds : List TestKind
allKinds =
    [ Pitch, Loudness, Rhythm, Time, Timbre, TonalMemory ]


type alias Choice =
    { label : String
    , keys : List String
    }


type alias Item =
    { notes : List Note
    , choices : List Choice
    , correct : Int
    , level : String
    , levelRank : Int
    , explanation : String
    , answerFrom : Float

    -- When each part of the item (first tone, second tone, ...) starts.
    , parts : List Float
    }


type alias Test =
    { kind : TestKind
    , practice : List Item
    , items : List Item
    }


type alias Info =
    { name : String
    , question : String
    , instructions : List String
    , part : String
    }


info : Mode -> TestKind -> Info
info mode kind =
    case mode of
        Classic ->
            classicInfo kind

        Threshold ->
            thresholdInfo kind


classicInfo : TestKind -> Info
classicInfo kind =
    case kind of
        Pitch ->
            { name = "Pitch"
            , question = "Was the second tone higher or lower?"
            , instructions =
                [ "You will hear two tones, one after the other. Decide whether the second tone is higher or lower in pitch than the first."
                , "The first tone is always 500 Hz. The difference starts at 17 Hz and shrinks to 2 Hz, which is very small. When unsure, guess."
                ]
            , part = "Tone"
            }

        Loudness ->
            { name = "Loudness"
            , question = "Was the second tone stronger or weaker?"
            , instructions =
                [ "You will hear two tones of the same pitch. Decide whether the second is stronger (louder) or weaker (softer) than the first."
                , "Differences range from 4 dB down to 0.5 dB. Don't touch your volume control during this test."
                ]
            , part = "Tone"
            }

        Rhythm ->
            { name = "Rhythm"
            , question = "Were the two rhythms the same or different?"
            , instructions =
                [ "You will hear a rhythmic pattern of clicks, a pause, and then a second pattern. Decide whether the two patterns are the same or different."
                , "Patterns grow from 5 to 7 clicks. When they differ, two neighboring intervals have traded places."
                , "The first click of each pattern is accented, and the labels under the record show which pattern is playing."
                ]
            , part = "Pattern"
            }

        Time ->
            { name = "Time"
            , question = "Was the second tone longer or shorter?"
            , instructions =
                [ "You will hear two tones of the same pitch and loudness. Decide whether the second lasts longer or shorter than the first."
                , "The first tone always lasts 0.8 seconds. The difference shrinks from 300 ms to 50 ms."
                ]
            , part = "Tone"
            }

        Timbre ->
            { name = "Timbre"
            , question = "Was the tone quality the same or different?"
            , instructions =
                [ "You will hear two tones with the same pitch and loudness. Decide whether their tone quality, their color, is the same or different."
                , "When they differ, the balance between the 3rd and 4th harmonics has shifted, by 16 dB at first and by 2 dB at the end."
                ]
            , part = "Tone"
            }

        TonalMemory ->
            { name = "Tonal memory"
            , question = "Which note was changed?"
            , instructions =
                [ "A short melody is played twice. In the second playing exactly one note is different. Identify it by its position: 1 for the first note, 2 for the second, and so on."
                , "Melodies grow from 3 to 5 notes."
                ]
            , part = "Playing"
            }


thresholdInfo : TestKind -> Info
thresholdInfo kind =
    let
        base =
            classicInfo kind

        first =
            List.take 1 base.instructions
    in
    case kind of
        Pitch ->
            { base
                | instructions =
                    first ++ [ "The first tone is always 500 Hz. The difference starts at 16 Hz and then follows your answers. When unsure, guess." ]
            }

        Loudness ->
            { base
                | instructions =
                    first ++ [ "The difference starts at 4 dB and then follows your answers. Don't touch your volume control during this test." ]
            }

        Rhythm ->
            { base
                | question = "Was the last click early or late?"
                , instructions =
                    [ "You will hear five clicks. The first four keep a steady beat; the last one comes a little early or a little late. Decide which."
                    , "The shift starts at 80 ms and then follows your answers."
                    ]
            }

        Time ->
            { base
                | instructions =
                    first ++ [ "The first tone always lasts 0.8 seconds. The difference starts at 300 ms and then follows your answers." ]
            }

        Timbre ->
            { base
                | question = "Which tone was the odd one out?"
                , instructions =
                    [ "You will hear three tones with the same pitch and loudness. Two are identical; the third has a different tone quality, a different color. Pick the odd one out: 1, 2 or 3."
                    , "The odd tone has a different balance between its 3rd and 4th harmonics. The shift starts at 16 dB and then follows your answers."
                    ]
            }

        TonalMemory ->
            { base
                | instructions =
                    first ++ [ "Melodies start at 3 notes and get longer for as long as you keep finding the changed note, up to 9 notes." ]
            }


generateAll : Mode -> Generator (List Test)
generateAll mode =
    sequence (List.map (generate mode) allKinds)


{-| A threshold test only has its practice items up front: the rest are
generated one at a time, at the level the staircase asks for.
-}
generate : Mode -> TestKind -> Generator Test
generate mode kind =
    case mode of
        Classic ->
            classic kind

        Threshold ->
            balanced 2 (adaptiveItemWith kind (ladder kind).start)
                |> Random.map (\practice -> Test kind practice [])


classic : TestKind -> Generator Test
classic kind =
    let
        build practice items =
            Random.map2 (Test kind) practice items
    in
    case kind of
        Pitch ->
            build
                (balanced 2 (pitchItem 0 17))
                (blocks pitchItem [ ( 17, 4 ), ( 12, 6 ), ( 8, 8 ), ( 5, 8 ), ( 4, 8 ), ( 3, 8 ), ( 2, 8 ) ])

        Loudness ->
            build
                (balanced 2 (loudnessItem 0 4))
                (blocks loudnessItem [ ( 4, 4 ), ( 3, 6 ), ( 2, 8 ), ( 1.5, 8 ), ( 1, 8 ), ( 0.75, 8 ), ( 0.5, 8 ) ])

        Rhythm ->
            build
                (balanced 2 (rhythmItem 0 5))
                (blocks rhythmItem [ ( 5, 10 ), ( 6, 10 ), ( 7, 10 ) ])

        Time ->
            build
                (balanced 2 (timeItem 0 0.3))
                (blocks timeItem [ ( 0.3, 5 ), ( 0.2, 7 ), ( 0.15, 8 ), ( 0.1, 10 ), ( 0.075, 10 ), ( 0.05, 10 ) ])

        Timbre ->
            build
                (balanced 2 (timbreItem 0 16))
                (blocks timbreItem [ ( 16, 10 ), ( 10, 10 ), ( 6, 10 ), ( 4, 10 ), ( 2, 10 ) ])

        TonalMemory ->
            build
                (balanced 2 (tonalItem 0 3))
                (blocks tonalItem [ ( 3, 10 ), ( 4, 10 ), ( 5, 10 ) ])



-- THRESHOLD MODE


{-| Where each staircase starts, how far it can go and how it steps.
Differences shrink by ratios; melodies grow a note at a time.
-}
ladder : TestKind -> Staircase.Rule
ladder kind =
    let
        shrinking start easiest hardest =
            { start = start
            , easiest = easiest
            , hardest = hardest
            , coarse = 2
            , fine = sqrt 2
            , scale = Shrinking
            , reversals = 10
            , discard = 2
            , maxTrials = 60
            }
    in
    case kind of
        Pitch ->
            shrinking 16 64 0.25

        Loudness ->
            shrinking 4 12 0.1

        Rhythm ->
            shrinking 0.08 0.2 0.003

        Time ->
            shrinking 0.3 0.6 0.005

        Timbre ->
            shrinking 16 32 0.5

        TonalMemory ->
            { start = 3
            , easiest = 2
            , hardest = 9
            , coarse = 1
            , fine = 1
            , scale = Growing
            , reversals = 6
            , discard = 2
            , maxTrials = 30
            }


adaptiveItem : TestKind -> Float -> Generator Item
adaptiveItem kind level =
    Random.uniform True [ False ] |> Random.andThen (adaptiveItemWith kind level)


adaptiveItemWith : TestKind -> Float -> Bool -> Generator Item
adaptiveItemWith kind level direction =
    case kind of
        Pitch ->
            pitchItem 0 level direction

        Loudness ->
            loudnessItem 0 level direction

        Rhythm ->
            timingItem level direction

        Time ->
            timeItem 0 level direction

        Timbre ->
            oddTimbreItem level

        TonalMemory ->
            tonalItem 0 (round level) direction


showLevel : TestKind -> Float -> String
showLevel kind level =
    case kind of
        Pitch ->
            fmt level ++ " Hz"

        Loudness ->
            fmt level ++ " dB"

        Rhythm ->
            fmt (level * 1000) ++ " ms"

        Time ->
            fmt (level * 1000) ++ " ms"

        Timbre ->
            fmt level ++ " dB"

        TonalMemory ->
            fmt level ++ " notes"


{-| The same level in the unit a musician would think in, where there is one.
-}
levelDetail : TestKind -> Float -> String
levelDetail kind level =
    case kind of
        Pitch ->
            fmt (1200 * logBase 2 ((500 + level) / 500)) ++ " cents at 500 Hz"

        Rhythm ->
            fmt (100 * level / pulse) ++ "% of the beat"

        Time ->
            fmt (100 * level / 0.8) ++ "% of the first tone's length"

        _ ->
            ""


{-| Rough figures from the psychoacoustic literature, for orientation only:
they were measured in sound booths with calibrated equipment.
-}
reference : TestKind -> String
reference kind =
    case kind of
        Pitch ->
            "For comparison: practiced listeners in a lab get down to roughly 1 Hz at this pitch; a few Hz is common without training."

        Loudness ->
            "For comparison: roughly 0.5 to 1 dB is the limit for practiced listeners. Below that, answers are mostly guesswork."

        Rhythm ->
            "For comparison: the best lab figures for a displaced beat are about 2.5% of the beat (Friberg & Sundberg, 1995), around 13 ms at this tempo."

        Time ->
            "For comparison: differences of roughly 5 to 10% in length are the usual limit, 40 to 80 ms for this tone."

        Timbre ->
            "There is no standard figure for this one; compare it with your own later attempts."

        TonalMemory ->
            "This is the melody length at which you find the changed note about 7 times in 10. There is no standard figure; compare it with your own later attempts."


{-| How long a threshold run usually takes: about 35 items for a difference
threshold, about 20 (longer) ones for tonal memory.
-}
typicalSeconds : TestKind -> Float
typicalSeconds kind =
    case kind of
        Pitch ->
            150

        Loudness ->
            150

        Rhythm ->
            160

        Time ->
            170

        Timbre ->
            190

        TonalMemory ->
            220



-- GENERATOR HELPERS


sequence : List (Generator a) -> Generator (List a)
sequence =
    List.foldr (Random.map2 (::)) (Random.constant [])


shuffle : List a -> Generator (List a)
shuffle xs =
    Random.list (List.length xs) (Random.float 0 1)
        |> Random.map
            (\keys ->
                List.map2 Tuple.pair keys xs
                    |> List.sortBy Tuple.first
                    |> List.map Tuple.second
            )


{-| `count` items, half of them made with `True` and half with `False`, in
random order.
-}
balanced : Int -> (Bool -> Generator Item) -> Generator (List Item)
balanced count make =
    let
        half =
            count // 2
    in
    shuffle (List.repeat half True ++ List.repeat (count - half) False)
        |> Random.andThen (List.map make >> sequence)


{-| Consecutive blocks of increasing difficulty.
-}
blocks : (Int -> a -> Bool -> Generator Item) -> List ( a, Int ) -> Generator (List Item)
blocks make spec =
    spec
        |> List.indexedMap (\rank ( level, count ) -> balanced count (make rank level))
        |> sequence
        |> Random.map List.concat


pick : Bool -> a -> a -> a
pick condition yes no =
    if condition then
        yes

    else
        no


num : Float -> String
num =
    String.fromFloat


ms : Float -> String
ms seconds =
    String.fromInt (round (seconds * 1000)) ++ " ms"


{-| Two or three significant digits.
-}
fmt : Float -> String
fmt x =
    let
        rounded factor =
            String.fromFloat (toFloat (round (x * factor)) / factor)
    in
    if x >= 20 then
        rounded 1

    else if x >= 2 then
        rounded 10

    else
        rounded 100


choice : String -> List String -> Choice
choice =
    Choice


numbered : Int -> List Choice
numbered n =
    List.range 1 n |> List.map (\i -> choice (String.fromInt i) [ String.fromInt i ])


sameRank : Int
sameRank =
    100



-- PITCH, LOUDNESS, TIME


pitchItem : Int -> Float -> Bool -> Generator Item
pitchItem rank diff up =
    let
        second =
            pick up (500 + diff) (500 - diff)
    in
    Random.constant
        { notes = [ tone 0 0.6 500, tone 1.2 0.6 second ]
        , choices = [ choice "Higher" [ "h", "ArrowUp" ], choice "Lower" [ "l", "ArrowDown" ] ]
        , correct = pick up 0 1
        , level = num diff ++ " Hz"
        , levelRank = rank
        , explanation = "The second tone was " ++ pick up "higher" "lower" ++ ": 500 Hz, then " ++ fmt second ++ " Hz."
        , answerFrom = 1.2
        , parts = [ 0, 1.2 ]
        }


loudnessItem : Int -> Float -> Bool -> Generator Item
loudnessItem rank db louder =
    Random.constant
        { notes =
            [ tone 0 0.6 440
            , tone 1.2 0.6 440 |> withGain (baseGain * dbToGain (pick louder db (negate db)))
            ]
        , choices = [ choice "Stronger" [ "s", "ArrowUp" ], choice "Weaker" [ "w", "ArrowDown" ] ]
        , correct = pick louder 0 1
        , level = num db ++ " dB"
        , levelRank = rank
        , explanation = "The second tone was " ++ num db ++ " dB " ++ pick louder "stronger" "weaker" ++ "."
        , answerFrom = 1.2
        , parts = [ 0, 1.2 ]
        }


timeItem : Int -> Float -> Bool -> Generator Item
timeItem rank diff longer =
    let
        second =
            pick longer (0.8 + diff) (0.8 - diff)
    in
    Random.constant
        { notes = [ tone 0 0.8 440, tone 1.5 second 440 ]
        , choices = [ choice "Longer" [ "l", "ArrowUp" ], choice "Shorter" [ "s", "ArrowDown" ] ]
        , correct = pick longer 0 1
        , level = ms diff
        , levelRank = rank
        , explanation = "The second tone was " ++ pick longer "longer" "shorter" ++ ": 800 ms, then " ++ ms second ++ "."
        , answerFrom = 1.5
        , parts = [ 0, 1.5 ]
        }



-- TIMBRE


sameDifferent : List Choice
sameDifferent =
    [ choice "Same" [ "s", "ArrowLeft" ], choice "Different" [ "d", "ArrowRight" ] ]


{-| A 180 Hz complex tone. `balance` is the level of the 3rd harmonic relative
to the 4th, in dB.
-}
timbreSpectrum : Float -> List Float
timbreSpectrum balance =
    normalize (List.map dbToGain [ 0, -6, -10 + balance / 2, -10 - balance / 2, -16 ])


timbreItem : Int -> Float -> Bool -> Generator Item
timbreItem rank diff different =
    Random.uniform 1 [ -1 ]
        |> Random.map
            (\sign ->
                let
                    first =
                        sign * diff / 2

                    second =
                        pick different (negate first) first

                    note start balance =
                        tone start 0.8 180 |> withHarmonics (timbreSpectrum balance)
                in
                { notes = [ note 0 first, note 1.4 second ]
                , choices = sameDifferent
                , correct = pick different 1 0
                , level = pick different (num diff ++ " dB") "Same pairs"
                , levelRank = pick different rank sameRank
                , explanation =
                    pick different
                        ("Different: the balance of the 3rd and 4th harmonics shifted by " ++ num diff ++ " dB.")
                        "Same: the two tones were identical."
                , answerFrom = 1.4
                , parts = [ 0, 1.4 ]
                }
            )


{-| Three tones, two with one spectrum and one with the mirrored balance.
Picking the odd one out has no "same" answer to hide behind, so a listener's
caution or eagerness to say "different" doesn't move the threshold.
-}
oddTimbreItem : Float -> Generator Item
oddTimbreItem diff =
    Random.map2 Tuple.pair (Random.int 0 2) (Random.uniform 1 [ -1 ])
        |> Random.map
            (\( odd, sign ) ->
                let
                    starts =
                        [ 0, 1.1, 2.2 ]

                    note i start =
                        tone start 0.7 180
                            |> withHarmonics (timbreSpectrum (pick (i == odd) (negate sign) sign * diff / 2))
                in
                { notes = List.indexedMap note starts
                , choices = numbered 3
                , correct = odd
                , level = fmt diff ++ " dB"
                , levelRank = 0
                , explanation =
                    "Tone "
                        ++ String.fromInt (odd + 1)
                        ++ " was the odd one: the balance of its 3rd and 4th harmonics differed by "
                        ++ fmt diff
                        ++ " dB."
                , answerFrom = 2.2
                , parts = starts
                }
            )



-- RHYTHM


beat : Float
beat =
    60 / 92


click : Float -> Note
click start =
    { start = start
    , duration = 0.09
    , freq = 600
    , gain = baseGain
    , harmonics = normalize [ 1, 0.4, 0.2 ]
    , attack = 0.004
    , release = 0.07
    }


{-| Clicks starting at `start`, separated by the given intervals (in beats).
The first click is accented so the start of each pattern stands out.
-}
clicks : Float -> List Float -> List Note
clicks start intervals =
    let
        ( last, acc ) =
            List.foldl (\iv ( t, notes ) -> ( t + iv * beat, click t :: notes )) ( start, [] ) intervals
    in
    List.reverse (click last :: acc)
        |> List.indexedMap (\i note -> pick (i == 0) (withGain (baseGain * dbToGain 6) note) note)


unequalPairs : List Float -> List Int
unequalPairs xs =
    List.map2 (/=) xs (List.drop 1 xs)
        |> List.indexedMap Tuple.pair
        |> List.filter Tuple.second
        |> List.map Tuple.first


rhythmIntervals : Int -> Generator (List Float)
rhythmIntervals n =
    Random.list n (Random.weighted ( 3, 0.5 ) [ ( 4, 1 ), ( 2, 1.5 ) ])
        |> Random.andThen
            (\ivs ->
                if List.isEmpty (unequalPairs ivs) then
                    rhythmIntervals n

                else
                    Random.constant ivs
            )


swapAt : Int -> List a -> List a
swapAt i xs =
    let
        arr =
            Array.fromList xs
    in
    case ( Array.get i arr, Array.get (i + 1) arr ) of
        ( Just a, Just b ) ->
            arr |> Array.set i b |> Array.set (i + 1) a |> Array.toList

        _ ->
            xs


swapNeighbors : List Float -> Generator (List Float)
swapNeighbors ivs =
    case unequalPairs ivs of
        [] ->
            Random.constant ivs

        first :: rest ->
            Random.uniform first rest |> Random.map (\i -> swapAt i ivs)


rhythmItem : Int -> Int -> Bool -> Generator Item
rhythmItem rank noteCount different =
    rhythmIntervals (noteCount - 1)
        |> Random.andThen
            (\a ->
                if different then
                    Random.map (Tuple.pair a) (swapNeighbors a)

                else
                    Random.constant ( a, a )
            )
        |> Random.map
            (\( a, b ) ->
                let
                    secondStart =
                        List.sum a * beat + 2.4
                in
                { notes = clicks 0 a ++ clicks secondStart b
                , choices = sameDifferent
                , correct = pick different 1 0
                , level = pick different (String.fromInt noteCount ++ " clicks") "Same pairs"
                , levelRank = pick different rank sameRank
                , explanation =
                    pick different
                        "Different: two neighboring intervals traded places."
                        "Same: the two patterns were identical."
                , answerFrom = secondStart
                , parts = [ 0, secondStart ]
                }
            )


pulse : Float
pulse =
    0.5


{-| Five clicks on a steady pulse, the last one displaced. Hearing whether a
beat lands early or late is the timing judgment a player makes all the time,
and its threshold comes out in milliseconds.
-}
timingItem : Float -> Bool -> Generator Item
timingItem shift late =
    let
        last =
            4 * pulse + pick late shift (negate shift)
    in
    Random.constant
        { notes = List.map click (List.map (\i -> toFloat i * pulse) (List.range 0 3) ++ [ last ])
        , choices = [ choice "Early" [ "e", "ArrowLeft" ], choice "Late" [ "l", "ArrowRight" ] ]
        , correct = pick late 1 0
        , level = fmt (shift * 1000) ++ " ms"
        , levelRank = 0
        , explanation = "The last click came " ++ fmt (shift * 1000) ++ " ms " ++ pick late "late" "early" ++ "."
        , answerFrom = last
        , parts = []
        }



-- TONAL MEMORY


scale : Array.Array Float
scale =
    -- C major, C4 to E5, as MIDI note numbers
    Array.fromList [ 60, 62, 64, 65, 67, 69, 71, 72, 74, 76 ]


scaleTop : Int
scaleTop =
    Array.length scale - 1


degreeFreq : Int -> Float
degreeFreq degree =
    let
        midi =
            Array.get degree scale |> Maybe.withDefault 69
    in
    440 * 2 ^ ((midi - 69) / 12)


melodyStep : Int -> Generator Int
melodyStep prev =
    Random.int -4 4
        |> Random.andThen
            (\s ->
                let
                    v =
                        prev + s
                in
                if s == 0 || v < 0 || v > scaleTop then
                    melodyStep prev

                else
                    Random.constant v
            )


melody : Int -> Generator (List Int)
melody n =
    let
        walk remaining acc =
            case acc of
                prev :: _ ->
                    if remaining <= 0 then
                        Random.constant (List.reverse acc)

                    else
                        melodyStep prev |> Random.andThen (\v -> walk (remaining - 1) (v :: acc))

                [] ->
                    Random.constant []
    in
    Random.int 0 scaleTop |> Random.andThen (\first -> walk (n - 1) [ first ])


{-| Change one note by one or two scale steps, never into a repeat of a
neighbor. Returns the changed position and the new melody.
-}
alterMelody : List Int -> Generator ( Int, List Int )
alterMelody mel =
    let
        arr =
            Array.fromList mel
    in
    Random.map2 Tuple.pair (Random.int 0 (Array.length arr - 1)) (Random.uniform -2 [ -1, 1, 2 ])
        |> Random.andThen
            (\( k, s ) ->
                let
                    v =
                        (Array.get k arr |> Maybe.withDefault 0) + s

                    neighbors =
                        List.filterMap (\j -> Array.get j arr) [ k - 1, k + 1 ]
                in
                if v < 0 || v > scaleTop || List.member v neighbors then
                    alterMelody mel

                else
                    Random.constant ( k, Array.toList (Array.set k v arr) )
            )


melodyNotes : Float -> List Int -> List Note
melodyNotes start =
    List.indexedMap
        (\i degree ->
            { start = start + toFloat i * 0.6
            , duration = 0.45
            , freq = degreeFreq degree
            , gain = baseGain
            , harmonics = normalize [ 1, 0.5, 0.3, 0.15 ]
            , attack = 0.02
            , release = 0.08
            }
        )


tonalItem : Int -> Int -> Bool -> Generator Item
tonalItem rank n _ =
    melody n
        |> Random.andThen (\mel -> Random.map (Tuple.pair mel) (alterMelody mel))
        |> Random.map
            (\( mel, ( k, changed ) ) ->
                let
                    went =
                        if List.drop k changed > List.drop k mel then
                            "up"

                        else
                            "down"

                    secondStart =
                        toFloat n * 0.6 + 1.0
                in
                { notes = melodyNotes 0 mel ++ melodyNotes secondStart changed
                , choices = numbered n
                , correct = k
                , level = String.fromInt n ++ " notes"
                , levelRank = rank
                , explanation = "Note " ++ String.fromInt (k + 1) ++ " changed: it went " ++ went ++ "."
                , answerFrom = secondStart
                , parts = [ 0, secondStart ]
                }
            )
