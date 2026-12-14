module Battery exposing
    ( Choice
    , Info
    , Item
    , Test
    , TestKind(..)
    , allKinds
    , generateAll
    , info
    )

{-| The six Seashore measures, modeled on the 1939 revision
(Seashore, Lewis & Saetveit). Items are synthesized rather than taken from
the original recordings, so the parameters below are approximations.
-}

import Array
import Audio exposing (Note, baseGain, dbToGain, normalize, tone, withGain, withHarmonics)
import Random exposing (Generator)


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


info : TestKind -> Info
info kind =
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


generateAll : Generator (List Test)
generateAll =
    sequence (List.map generate allKinds)


generate : TestKind -> Generator Test
generate kind =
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


choice : String -> List String -> Choice
choice =
    Choice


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
        , explanation = "The second tone was " ++ pick up "higher" "lower" ++ ": 500 Hz, then " ++ num second ++ " Hz."
        , answerFrom = 1.2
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
                }
            )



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
    Random.int (-4) 4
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
    Random.map2 Tuple.pair (Random.int 0 (Array.length arr - 1)) (Random.uniform (-2) [ -1, 1, 2 ])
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
                , choices = List.range 1 n |> List.map (\i -> choice (String.fromInt i) [ String.fromInt i ])
                , correct = k
                , level = String.fromInt n ++ " notes"
                , levelRank = rank
                , explanation = "Note " ++ String.fromInt (k + 1) ++ " changed: it went " ++ went ++ "."
                , answerFrom = secondStart
                }
            )
