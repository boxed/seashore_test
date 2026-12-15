port module Main exposing (main)

import Array exposing (Array)
import Audio
import Battery exposing (Choice, Item, Mode(..), Test, TestKind)
import Browser
import Browser.Events
import Dict exposing (Dict)
import Html exposing (Html, button, div, footer, h1, h2, h3, header, input, label, li, main_, p, section, span, strong, text, ul)
import Html.Attributes exposing (attribute, checked, class, classList, disabled, name, style, type_)
import Html.Events exposing (onCheck, onClick)
import Json.Decode as D
import Json.Encode as E
import Process
import Random
import Staircase exposing (Estimate(..), Scale(..), Staircase)
import Svg
import Svg.Attributes as SA
import Task


port playClip : E.Value -> Cmd msg


port stopAudio : () -> Cmd msg


port clipPart : ({ id : Int, part : Int } -> msg) -> Sub msg


port clipCue : (Int -> msg) -> Sub msg


port clipEnded : (Int -> msg) -> Sub msg


main : Program Int Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = subscriptions
        }



-- MODEL


{-| `responses` holds the answers of a classic test and `tracks` the
staircase of a threshold test, both keyed by the test's place in the session.
`part` is which part of the sounding clip has been reached.
-}
type alias Model =
    { seed : Random.Seed
    , mode : Mode
    , catalog : List Test
    , selected : List TestKind
    , session : Array Test
    , responses : Dict Int (List Response)
    , tracks : Dict Int Staircase
    , phase : Phase
    , clipCounter : Int
    , sounding : Maybe Int
    , part : Int
    }


type alias Response =
    { item : Item
    , answer : Int
    }


type Phase
    = Intro
    | Briefing Int
    | Trial TrialState
    | PracticeDone Int
    | Results


type alias TrialState =
    { test : Int
    , practice : Bool
    , position : Int
    , stage : Stage
    , item : Item
    }


type Stage
    = Ready
    | Playing Int
    | Answering
    | Feedback Int


type alias TrialKey =
    ( Int, Bool, Int )


trialKey : TrialState -> TrialKey
trialKey t =
    ( t.test, t.practice, t.position )


init : Int -> ( Model, Cmd Msg )
init seed =
    ( newSession (Random.initialSeed seed) Classic Battery.allKinds 0, Cmd.none )


{-| `clipCounter` carries over from the previous session, so that a clip
still sounding from it can't be mistaken for one of the new session's.
-}
newSession : Random.Seed -> Mode -> List TestKind -> Int -> Model
newSession seed0 mode selected clipCounter =
    let
        ( catalog, seed ) =
            Random.step (Battery.generateAll mode) seed0
    in
    { seed = seed
    , mode = mode
    , catalog = catalog
    , selected = selected
    , session = Array.empty
    , responses = Dict.empty
    , tracks = Dict.empty
    , phase = Intro
    , clipCounter = clipCounter
    , sounding = Nothing
    , part = 0
    }



-- UPDATE


type Msg
    = SetMode Mode
    | ToggleKind TestKind Bool
    | PlayReference
    | Begin
    | StartPractice Int
    | StartMain Int
    | PlayDue TrialKey
    | ClipPart { id : Int, part : Int }
    | ClipCue Int
    | ClipEnded Int
    | Answer Int
    | Next
    | KeyPressed String
    | EndSession
    | Restart


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        SetMode mode ->
            ( newSession model.seed mode model.selected model.clipCounter, stopAudio () )

        ToggleKind kind on ->
            ( { model
                | selected =
                    List.filter
                        (\k -> pick (k == kind) on (List.member k model.selected))
                        Battery.allKinds
              }
            , Cmd.none
            )

        PlayReference ->
            let
                ( m, _, cmd ) =
                    play 0 [] Audio.referenceTone model
            in
            ( m, cmd )

        Begin ->
            if List.isEmpty model.selected then
                ( model, Cmd.none )

            else
                ( { model
                    | session =
                        model.catalog
                            |> List.filter (\t -> List.member t.kind model.selected)
                            |> Array.fromList
                    , responses = Dict.empty
                    , tracks = Dict.empty
                    , phase = Briefing 0
                  }
                , Cmd.none
                )

        StartPractice test ->
            startTrial test True model

        StartMain test ->
            startTrial test False model

        PlayDue key ->
            case model.phase of
                Trial t ->
                    if trialKey t == key && t.stage == Ready then
                        let
                            ( m, id, cmd ) =
                                play t.item.answerFrom t.item.parts t.item.notes model
                        in
                        ( { m | phase = Trial { t | stage = Playing id } }, cmd )

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        ClipPart { id, part } ->
            ( pick (model.sounding == Just id) { model | part = part } model, Cmd.none )

        ClipCue id ->
            ( openAnswers id model, Cmd.none )

        ClipEnded id ->
            ( openAnswers id
                { model | sounding = pick (model.sounding == Just id) Nothing model.sounding }
            , Cmd.none
            )

        Answer answer ->
            case model.phase of
                Trial t ->
                    if t.stage /= Answering then
                        ( model, Cmd.none )

                    else
                        let
                            silenced =
                                { model | sounding = Nothing }

                            ( m, cmd ) =
                                if t.practice then
                                    ( { silenced | phase = Trial { t | stage = Feedback answer } }, Cmd.none )

                                else
                                    advance t (record t answer silenced)
                        in
                        ( m, Cmd.batch [ stopAudio (), cmd ] )

                _ ->
                    ( model, Cmd.none )

        Next ->
            case model.phase of
                Trial t ->
                    case t.stage of
                        Feedback _ ->
                            advance t model

                        _ ->
                            ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        KeyPressed key ->
            onKey key model

        EndSession ->
            ( { model | phase = Results }, Cmd.none )

        Restart ->
            ( newSession model.seed model.mode model.selected model.clipCounter, Cmd.none )


onKey : String -> Model -> ( Model, Cmd Msg )
onKey key model =
    let
        enter m =
            if key == "Enter" then
                update m model

            else
                ( model, Cmd.none )
    in
    case model.phase of
        Intro ->
            enter Begin

        Briefing test ->
            enter (StartPractice test)

        PracticeDone test ->
            enter (StartMain test)

        Trial t ->
            case t.stage of
                Answering ->
                    case choiceForKey key t.item.choices of
                        Just answer ->
                            update (Answer answer) model

                        Nothing ->
                            ( model, Cmd.none )

                Feedback _ ->
                    if key == "Enter" || key == " " then
                        update Next model

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        Results ->
            ( model, Cmd.none )


choiceForKey : String -> List Choice -> Maybe Int
choiceForKey key choices =
    choices
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, c ) -> List.any (\k -> String.toLower k == String.toLower key) c.keys)
        |> List.head
        |> Maybe.map Tuple.first


openAnswers : Int -> Model -> Model
openAnswers id model =
    case model.phase of
        Trial t ->
            if t.stage == Playing id then
                { model | phase = Trial { t | stage = Answering } }

            else
                model

        _ ->
            model


play : Float -> List Float -> List Audio.Note -> Model -> ( Model, Int, Cmd Msg )
play cue parts notes model =
    let
        id =
            model.clipCounter + 1
    in
    ( { model | clipCounter = id, sounding = Just id, part = 0 }
    , id
    , playClip (Audio.encodeClip id cue parts notes)
    )


startTrial : Int -> Bool -> Model -> ( Model, Cmd Msg )
startTrial test practice model =
    let
        fresh =
            if practice then
                model

            else
                { model
                    | responses = Dict.remove test model.responses
                    , tracks = Dict.remove test model.tracks
                }
    in
    goTo test practice 0 900 fresh


advance : TrialState -> Model -> ( Model, Cmd Msg )
advance t model =
    goTo t.test t.practice (t.position + 1) 700 model


{-| Move to the item at `position`, or to whatever follows the test when
there is none.
-}
goTo : Int -> Bool -> Int -> Float -> Model -> ( Model, Cmd Msg )
goTo test practice position delay model =
    case itemAt test practice position model of
        ( Just item, m ) ->
            let
                trial =
                    { test = test, practice = practice, position = position, stage = Ready, item = item }
            in
            ( { m | phase = Trial trial }, schedule delay trial )

        ( Nothing, m ) ->
            if practice then
                ( { m | phase = PracticeDone test }, Cmd.none )

            else if test + 1 < Array.length m.session then
                ( { m | phase = Briefing (test + 1) }, Cmd.none )

            else
                ( { m | phase = Results }, Cmd.none )


schedule : Float -> TrialState -> Cmd Msg
schedule delay trial =
    Process.sleep delay |> Task.perform (\_ -> PlayDue (trialKey trial))


{-| Practice and classic items come from the test's lists. A threshold item
is generated at the level its staircase has reached, until the staircase is
finished.
-}
itemAt : Int -> Bool -> Int -> Model -> ( Maybe Item, Model )
itemAt index practice position model =
    case Array.get index model.session of
        Nothing ->
            ( Nothing, model )

        Just test ->
            if practice then
                ( test.practice |> List.drop position |> List.head, model )

            else
                case model.mode of
                    Classic ->
                        ( test.items |> List.drop position |> List.head, model )

                    Threshold ->
                        let
                            rule =
                                Battery.ladder test.kind

                            track =
                                trackFor index test model
                        in
                        if Staircase.finished rule track then
                            ( Nothing, model )

                        else
                            let
                                ( item, seed ) =
                                    Random.step (Battery.adaptiveItem test.kind track.level) model.seed
                            in
                            ( Just item, { model | seed = seed } )


trackFor : Int -> Test -> Model -> Staircase
trackFor index test model =
    Dict.get index model.tracks
        |> Maybe.withDefault (Staircase.init (Battery.ladder test.kind))


record : TrialState -> Int -> Model -> Model
record t answer model =
    case ( model.mode, Array.get t.test model.session ) of
        ( Threshold, Just test ) ->
            let
                track =
                    Staircase.answer (Battery.ladder test.kind) (answer == t.item.correct) (trackFor t.test test model)
            in
            { model | tracks = Dict.insert t.test track model.tracks }

        _ ->
            { model
                | responses =
                    Dict.update t.test
                        (\rs -> Just ({ item = t.item, answer = answer } :: Maybe.withDefault [] rs))
                        model.responses
            }


pick : Bool -> a -> a -> a
pick condition yes no =
    if condition then
        yes

    else
        no



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.batch
        [ clipPart ClipPart
        , clipCue ClipCue
        , clipEnded ClipEnded
        , Browser.Events.onKeyDown keyDecoder
        ]


keyDecoder : D.Decoder Msg
keyDecoder =
    D.map4
        (\key tag repeat modified ->
            let
                activatesButton =
                    tag == "BUTTON" && (key == "Enter" || key == " ")
            in
            if repeat || modified || activatesButton then
                D.fail "ignored"

            else
                D.succeed (KeyPressed key)
        )
        (D.field "key" D.string)
        (D.oneOf [ D.at [ "target", "tagName" ] D.string, D.succeed "" ])
        (D.oneOf [ D.field "repeat" D.bool, D.succeed False ])
        (D.map3 (\a b c -> a || b || c)
            (D.field "ctrlKey" D.bool)
            (D.field "metaKey" D.bool)
            (D.field "altKey" D.bool)
        )
        |> D.andThen identity



-- VIEW


view : Model -> Html Msg
view model =
    div [ class "page" ]
        [ header [ class "masthead" ]
            [ span [ class "mast-title" ] [ text "Measures of Musical Talents" ]
            , span [ class "mast-meta" ] [ text "after C. E. Seashore, 1919 · 1939" ]
            ]
        , main_ [] [ viewPhase model ]
        , footer [ class "colophon" ]
            [ text "Tones are synthesized in your browser. Use headphones." ]
        ]


viewPhase : Model -> Html Msg
viewPhase model =
    case model.phase of
        Intro ->
            viewIntro model

        Briefing test ->
            withTest model test 0 (viewBriefing model test)

        PracticeDone test ->
            withTest model test 0 (viewPracticeDone model test)

        Trial t ->
            withTest model t.test (pick t.practice 0 t.position) (viewTrial model t)

        Results ->
            viewResults model


{-| Render a screen belonging to one test, under the progress bar for the
whole session. `done` is how many of the test's items have been answered.
-}
withTest : Model -> Int -> Int -> (Test -> Html Msg) -> Html Msg
withTest model index done render =
    case Array.get index model.session of
        Just test ->
            div [] [ viewSessionProgress model index test done, render test ]

        Nothing ->
            text ""


viewSessionProgress : Model -> Int -> Test -> Int -> Html Msg
viewSessionProgress model current currentTest done =
    let
        ( fraction, secondsHere ) =
            testProgress model current currentTest done

        segment i test =
            let
                fill =
                    if i < current then
                        1

                    else if i == current then
                        fraction

                    else
                        0
            in
            div [ classList [ ( "seg", True ), ( "done", i < current ), ( "current", i == current ) ] ]
                [ div [ class "seg-bar" ]
                    [ div [ class "seg-fill", style "width" (String.fromFloat (100 * fill) ++ "%") ] [] ]
                , span [ class "seg-name" ] [ text (Battery.info model.mode test.kind).name ]
                ]

        later =
            model.session |> Array.toList |> List.drop (current + 1)

        secondsLeft =
            secondsHere + List.sum (List.map (testSeconds model.mode) later)
    in
    div [ class "session" ]
        [ div [ class "session-head" ]
            [ span [] [ text (testHeading model current) ]
            , span [] [ text ("about " ++ String.fromInt (max 1 (round (secondsLeft / 60))) ++ " min left") ]
            ]
        , div [ class "segments" ] (List.indexedMap segment (Array.toList model.session))
        ]


{-| How far through a test the listener is, and roughly how many seconds of
it remain. A threshold test has no fixed length, so its progress is that of
its staircase.
-}
testProgress : Model -> Int -> Test -> Int -> ( Float, Float )
testProgress model index test done =
    case model.mode of
        Classic ->
            ( toFloat done / toFloat (max 1 (List.length test.items))
            , itemSeconds (List.drop done test.items)
            )

        Threshold ->
            let
                fraction =
                    Dict.get index model.tracks
                        |> Maybe.map (Staircase.progress (Battery.ladder test.kind))
                        |> Maybe.withDefault 0
            in
            ( fraction, (1 - fraction) * Battery.typicalSeconds test.kind )


itemSeconds : List Item -> Float
itemSeconds items =
    items
        |> List.map (\item -> Audio.clipLength item.notes + 2.5)
        |> List.sum


testSeconds : Mode -> Test -> Float
testSeconds mode test =
    itemSeconds test.practice
        + (case mode of
            Classic ->
                itemSeconds test.items

            Threshold ->
                Battery.typicalSeconds test.kind
          )


estimatedMinutes : Mode -> List Test -> Int
estimatedMinutes mode tests =
    max 1 (round (List.sum (List.map (testSeconds mode) tests) / 60))


viewIntro : Model -> Html Msg
viewIntro model =
    let
        chosen =
            List.filter (\t -> List.member t.kind model.selected) model.catalog
    in
    div [ class "intro" ]
        [ h1 [] [ text "The Seashore Test" ]
        , p [ class "lede" ]
            [ text "Six listening tests devised by the psychologist Carl Seashore to measure what he considered the elementary capacities of musical talent: hearing differences in pitch, loudness, rhythm, time and timbre, and remembering a melody." ]
        , section []
            [ h3 [] [ text "Version" ]
            , div [ class "test-list" ]
                [ viewModeOption model
                    Classic
                    "Classic"
                    "Seashore's format: a fixed set of items per test, from easy to very hard, scored as the number right."
                , viewModeOption model
                    Threshold
                    "Threshold"
                    "Each test follows your answers to the smallest difference you can reliably hear and reports it in Hz, dB or milliseconds. Rhythm and timbre use redesigned items."
                ]
            ]
        , section []
            [ h3 [] [ text "Before you begin" ]
            , ul [ class "rules" ]
                [ li [] [ text "Wear headphones and sit somewhere quiet." ]
                , li [] [ text "Play the reference tone and set your volume so it is clear but comfortable. Then leave the volume alone until you're done." ]
                , li [] [ text "Each item is played once. You can answer as soon as the buttons become active, without waiting for the sound to finish. If you are unsure, guess: there is no penalty." ]
                , li []
                    [ text
                        (case model.mode of
                            Classic ->
                                "Each test gets harder as it goes and plays every item, so expect the last ones to be at or past your limit."

                            Threshold ->
                                "Each test adapts to you: two right answers in a row make the next item harder, a miss makes it easier, until it has settled on your threshold. A single slip only costs one step."
                        )
                    ]
                , li [] [ text "You can answer with the keyboard; the keys are shown on the buttons." ]
                ]
            , button [ class "btn", onClick PlayReference ] [ text "▶ Play reference tone" ]
            ]
        , section []
            [ h3 [] [ text "Tests" ]
            , div [ class "test-list" ] (List.map (viewTestOption model) model.catalog)
            ]
        , div [ class "actions" ]
            [ button
                [ class "btn primary"
                , onClick Begin
                , disabled (List.isEmpty chosen)
                ]
                [ text ("Begin · about " ++ String.fromInt (estimatedMinutes model.mode chosen) ++ " min") ]
            ]
        ]


viewModeOption : Model -> Mode -> String -> String -> Html Msg
viewModeOption model mode title description =
    label [ class "test-option mode-option" ]
        [ input
            [ type_ "radio"
            , name "mode"
            , checked (model.mode == mode)
            , onCheck (\_ -> SetMode mode)
            ]
            []
        , span [ class "test-name" ] [ text title ]
        , span [ class "test-q" ] [ text description ]
        ]


viewTestOption : Model -> Test -> Html Msg
viewTestOption model test =
    let
        inf =
            Battery.info model.mode test.kind

        size =
            case model.mode of
                Classic ->
                    String.fromInt (List.length test.items) ++ " items"

                Threshold ->
                    "adaptive"
    in
    label [ class "test-option" ]
        [ input
            [ type_ "checkbox"
            , checked (List.member test.kind model.selected)
            , onCheck (ToggleKind test.kind)
            ]
            []
        , span [ class "test-name" ] [ text inf.name ]
        , span [ class "test-q" ] [ text inf.question ]
        , span [ class "test-count" ]
            [ text (size ++ " · " ++ String.fromInt (estimatedMinutes model.mode [ test ]) ++ " min") ]
        ]


testHeading : Model -> Int -> String
testHeading model index =
    "Test " ++ String.fromInt (index + 1) ++ " of " ++ String.fromInt (Array.length model.session)


viewBriefing : Model -> Int -> Test -> Html Msg
viewBriefing model index test =
    let
        inf =
            Battery.info model.mode test.kind

        sample =
            List.head (test.practice ++ test.items) |> Maybe.map .choices |> Maybe.withDefault []
    in
    div [ class "briefing" ]
        [ h2 [] [ text inf.name ]
        , div [] (List.map (\s -> p [] [ text s ]) inf.instructions)
        , div [ class "sample" ]
            [ span [ class "sample-label" ] [ text "You'll answer with" ]
            , div [ class "choices small" ] (List.map viewSampleChoice sample)
            ]
        , div [ class "actions" ]
            [ button [ class "btn primary", onClick (StartPractice index) ]
                [ text ("Practice · " ++ String.fromInt (List.length test.practice) ++ " items") ]
            , button [ class "btn", onClick (StartMain index) ] [ text "Skip practice" ]
            ]
        ]


viewSampleChoice : Choice -> Html Msg
viewSampleChoice c =
    div [ class "choice static" ]
        [ span [ class "choice-label" ] [ text c.label ]
        , viewKeyHint c
        ]


viewPracticeDone : Model -> Int -> Test -> Html Msg
viewPracticeDone model index test =
    let
        inf =
            Battery.info model.mode test.kind

        ahead =
            case model.mode of
                Classic ->
                    "The test has "
                        ++ String.fromInt (List.length test.items)
                        ++ " items. It starts easy and gets harder, and every item is played. You won't be told whether your answers are right until the end."

                Threshold ->
                    "The test starts easy and then follows your answers: two right in a row make the next item harder, a miss makes it easier. It ends once it has settled on your threshold, usually after 20 to 40 items. You won't be told whether your answers are right."
    in
    div [ class "briefing" ]
        [ p [ class "eyebrow" ] [ text inf.name ]
        , h2 [] [ text "Practice complete" ]
        , p [] [ text ahead ]
        , div [ class "actions" ]
            [ button [ class "btn primary", onClick (StartMain index) ] [ text "Start the test" ] ]
        ]


viewKeyHint : Choice -> Html Msg
viewKeyHint c =
    if c.keys == [ c.label ] then
        text ""

    else
        span [ class "key" ] [ text (keyHint c.keys) ]


keyHint : List String -> String
keyHint keys =
    keys
        |> List.map
            (\k ->
                case k of
                    "ArrowUp" ->
                        "↑"

                    "ArrowDown" ->
                        "↓"

                    "ArrowLeft" ->
                        "←"

                    "ArrowRight" ->
                        "→"

                    _ ->
                        String.toUpper k
            )
        |> String.join " · "


viewTrial : Model -> TrialState -> Test -> Html Msg
viewTrial model t test =
    let
        inf =
            Battery.info model.mode test.kind

        status =
            case t.stage of
                Ready ->
                    "Get ready…"

                Playing _ ->
                    "Listen"

                Answering ->
                    inf.question

                Feedback _ ->
                    inf.question

        number =
            String.fromInt (t.position + 1)

        counter =
            if t.practice then
                "Practice " ++ number ++ " of " ++ String.fromInt (List.length test.practice)

            else
                case model.mode of
                    Classic ->
                        "Item " ++ number ++ " of " ++ String.fromInt (List.length test.items)

                    Threshold ->
                        "Item " ++ number
    in
    div [ class "trial" ]
        [ div [ class "trial-head" ]
            [ span [ class "eyebrow" ] [ text inf.name ]
            , span [ classList [ ( "counter", True ), ( "practice", t.practice ) ] ] [ text counter ]
            ]
        , div [ class "turntable" ]
            [ div
                [ classList
                    [ ( "record", True )
                    , ( "spinning", model.sounding /= Nothing && t.stage /= Ready )
                    , ( "waiting", t.stage == Ready )
                    ]
                ]
                [ div [ class "record-label" ]
                    [ span [] [ text inf.name ]
                    , strong [] [ text number ]
                    ]
                ]
            ]
        , viewParts inf.part (List.length t.item.parts) (activePart model t)
        , p [ classList [ ( "status", True ), ( "question", not (isPlaying t.stage) && t.stage /= Ready ) ], attribute "aria-live" "polite" ]
            [ text status ]
        , viewChoices t
        , case t.stage of
            Feedback answer ->
                viewFeedback answer t.item

            _ ->
                text ""
        , div [ class "trial-foot" ]
            [ button [ class "link", onClick EndSession ] [ text "End session and see results" ] ]
        ]


{-| Which part of the item is sounding, counted from 0.
-}
activePart : Model -> TrialState -> Maybe Int
activePart model t =
    if t.stage == Ready || model.sounding == Nothing then
        Nothing

    else
        Just model.part


{-| One label per part of the item. An item that isn't made of separate
parts, like a single run of clicks, gets none.
-}
viewParts : String -> Int -> Maybe Int -> Html Msg
viewParts label count active =
    if count < 2 then
        text ""

    else
        div [ class "parts" ]
            (List.map
                (\n ->
                    span [ classList [ ( "part", True ), ( "on", active == Just n ) ] ]
                        [ text (label ++ " " ++ String.fromInt (n + 1)) ]
                )
                (List.range 0 (count - 1))
            )


isPlaying : Stage -> Bool
isPlaying stage =
    case stage of
        Playing _ ->
            True

        _ ->
            False


viewChoices : TrialState -> Html Msg
viewChoices t =
    let
        item =
            t.item

        count =
            List.length item.choices

        feedbackFor =
            case t.stage of
                Feedback a ->
                    Just a

                _ ->
                    Nothing
    in
    div [ classList [ ( "choices", True ), ( "numbers", count > 2 ), ( "many", count > 6 ) ] ]
        (List.indexedMap
            (\i c ->
                button
                    [ classList
                        [ ( "choice", True )
                        , ( "chosen", feedbackFor == Just i )
                        , ( "right", feedbackFor /= Nothing && item.correct == i )
                        ]
                    , disabled (t.stage /= Answering)
                    , onClick (Answer i)
                    ]
                    [ span [ class "choice-label" ] [ text c.label ]
                    , viewKeyHint c
                    ]
            )
            item.choices
        )


viewFeedback : Int -> Item -> Html Msg
viewFeedback answer item =
    let
        correct =
            answer == item.correct
    in
    div [ classList [ ( "feedback", True ), ( "correct", correct ), ( "wrong", not correct ) ] ]
        [ strong [] [ text (pick correct "Correct. " "Not quite. ") ]
        , text item.explanation
        , div [ class "actions" ]
            [ button [ class "btn primary", onClick Next ] [ text "Next ↵" ] ]
        ]



-- RESULTS


viewResults : Model -> Html Msg
viewResults model =
    let
        tests =
            Array.toIndexedList model.session

        cards =
            case model.mode of
                Classic ->
                    tests
                        |> List.filterMap
                            (\( i, test ) ->
                                Dict.get i model.responses
                                    |> Maybe.map (\rs -> viewScoreCard test (List.reverse rs))
                            )

                Threshold ->
                    tests
                        |> List.filterMap
                            (\( i, test ) ->
                                Dict.get i model.tracks
                                    |> Maybe.map (viewThresholdCard test)
                            )

        caveat =
            case model.mode of
                Classic ->
                    "Seashore's published norms are percentile ranks by school grade, measured with his phonograph recordings. These synthesized items are modeled on the 1939 revision but are not calibrated against those norms, so a score here can't be looked up in the original tables. Compare it with your own later attempts, or take the threshold version for figures in Hz, dB and milliseconds."

                Threshold ->
                    "Each figure is the level at which you answer correctly about 71% of the time, found with a two-down, one-up staircase and averaged over its last turning points. On the charts, filled dots are right answers and open dots are misses. A run this short is precise to within about 40% either way, and headphones, room noise and volume all shift the result, so read these as estimates rather than lab measurements."
    in
    div [ class "results" ]
        [ p [ class "eyebrow" ] [ text "Results" ]
        , h2 [] [ text "Your profile" ]
        , if List.isEmpty cards then
            p [] [ text "No test items were answered." ]

          else
            div [] cards
        , p [ class "caveat" ] [ text caveat ]
        , div [ class "actions" ]
            [ button [ class "btn primary", onClick Restart ] [ text "Start over with new items" ] ]
        ]


viewScoreCard : Test -> List Response -> Html Msg
viewScoreCard test responses =
    let
        answered =
            List.length responses

        total =
            List.length test.items

        right =
            List.length (List.filter isCorrect responses)

        percent =
            100 * toFloat right / toFloat (max 1 answered)

        note =
            String.fromInt (round percent)
                ++ "% correct."
                ++ pick (answered < total) (" Ended after " ++ String.fromInt answered ++ " of " ++ String.fromInt total ++ " items.") ""
    in
    section [ class "result-card" ]
        [ div [ class "result-head" ]
            [ h3 [] [ text (Battery.info Classic test.kind).name ]
            , span [ class "score" ]
                [ strong [] [ text (String.fromInt right) ]
                , text (" / " ++ String.fromInt answered)
                ]
            ]
        , div [ class "meter" ]
            [ div [ class "meter-fill", style "width" (String.fromFloat percent ++ "%") ] [] ]
        , p [ class "result-note" ] [ text note ]
        , div [ class "breakdown" ] (List.map viewLevelRow (byLevel responses))
        ]


isCorrect : Response -> Bool
isCorrect r =
    r.answer == r.item.correct


byLevel : List Response -> List ( String, Int, Int )
byLevel responses =
    responses
        |> List.foldl
            (\r acc ->
                Dict.update r.item.levelRank
                    (\entry ->
                        case entry of
                            Just ( name, c, n ) ->
                                Just ( name, c + pick (isCorrect r) 1 0, n + 1 )

                            Nothing ->
                                Just ( r.item.level, pick (isCorrect r) 1 0, 1 )
                    )
                    acc
            )
            Dict.empty
        |> Dict.values


viewLevelRow : ( String, Int, Int ) -> Html Msg
viewLevelRow ( name, right, count ) =
    div [ class "level-row" ]
        [ span [ class "level-name" ] [ text name ]
        , div [ class "level-bar" ]
            [ div [ style "width" (String.fromFloat (100 * toFloat right / toFloat (max 1 count)) ++ "%") ] [] ]
        , span [ class "level-score" ] [ text (String.fromInt right ++ "/" ++ String.fromInt count) ]
        ]


viewThresholdCard : Test -> Staircase -> Html Msg
viewThresholdCard test track =
    let
        rule =
            Battery.ladder test.kind

        show =
            Battery.showLevel test.kind

        trials =
            List.reverse track.trials

        outcome =
            Staircase.estimate rule track

        -- "smaller is better" for a difference, "larger is better" for a melody length
        beyond better bound =
            case ( rule.scale, better ) of
                ( Shrinking, True ) ->
                    "under " ++ show bound

                ( Shrinking, False ) ->
                    "over " ++ show bound

                ( Growing, True ) ->
                    show bound ++ " or more"

                ( Growing, False ) ->
                    "under " ++ show bound

        ( headline, comment ) =
            case outcome of
                Measured value ->
                    ( show value, Battery.levelDetail test.kind value )

                Better bound ->
                    ( beyond True bound, "Better than this test can measure" )

                Worse bound ->
                    ( beyond False bound, "Beyond the easiest items of this test" )

                Unsettled ->
                    ( "–", "Too few answers to place a threshold" )

        facts =
            [ comment
            , String.fromInt (List.length trials) ++ " items"
            , pick (Staircase.finished rule track) "" "ended before the test had settled, so this is a rough figure"
            ]
                |> List.filter (not << String.isEmpty)
                |> String.join " · "

        marker =
            case outcome of
                Measured value ->
                    Just value

                _ ->
                    Nothing
    in
    section [ class "result-card" ]
        [ div [ class "result-head" ]
            [ h3 [] [ text (Battery.info Threshold test.kind).name ]
            , span [ class "score" ] [ strong [] [ text headline ] ]
            ]
        , viewTrack rule show trials marker
        , p [ class "result-note" ] [ text (facts ++ ". " ++ Battery.reference test.kind) ]
        ]


{-| The staircase as a chart: one dot per item at the level it was played
at, filled when answered correctly, with a dashed line at the threshold.
Differences are drawn on a log scale, since they change by ratios.
-}
viewTrack : Staircase.Rule -> (Float -> String) -> List Staircase.Trial -> Maybe Float -> Html Msg
viewTrack rule show trials threshold =
    let
        scaled level =
            case rule.scale of
                Shrinking ->
                    logBase e level

                Growing ->
                    level

        levels =
            List.map .level trials

        lowest =
            List.minimum levels |> Maybe.withDefault rule.start

        highest =
            List.maximum levels |> Maybe.withDefault rule.start

        range =
            max 1.0e-9 (scaled highest - scaled lowest)

        ( width, height ) =
            ( 600, 110 )

        ( padX, padY ) =
            ( 8, 10 )

        x i =
            padX + toFloat i * (width - 2 * padX) / toFloat (max 1 (List.length trials - 1))

        y level =
            padY + (scaled highest - scaled level) / range * (height - 2 * padY)

        coordinate value =
            String.fromFloat (toFloat (round (value * 10)) / 10)

        dot i trial =
            Svg.circle
                [ SA.cx (coordinate (x i))
                , SA.cy (coordinate (y trial.level))
                , SA.r "4"
                , SA.class (pick trial.correct "track-hit" "track-miss")
                ]
                []

        path =
            trials
                |> List.indexedMap (\i trial -> coordinate (x i) ++ "," ++ coordinate (y trial.level))
                |> String.join " "

        line =
            case threshold of
                Just value ->
                    [ Svg.line
                        [ SA.x1 "0"
                        , SA.x2 (String.fromFloat width)
                        , SA.y1 (coordinate (y value))
                        , SA.y2 (coordinate (y value))
                        , SA.class "track-level"
                        ]
                        []
                    ]

                Nothing ->
                    []
    in
    div [ class "track" ]
        [ Svg.svg
            [ SA.viewBox ("0 0 " ++ String.fromFloat width ++ " " ++ String.fromFloat height)
            , SA.class "track-plot"
            , attribute "role" "img"
            , attribute "aria-label" "Level of each item over the course of the test"
            ]
            (line ++ Svg.polyline [ SA.points path, SA.class "track-path" ] [] :: List.indexedMap dot trials)
        , div [ class "track-scale" ]
            [ span [] [ text (show highest) ]
            , span [] [ text (show lowest) ]
            ]
        ]
