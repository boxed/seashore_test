port module Main exposing (main)

import Array exposing (Array)
import Audio
import Battery exposing (Choice, Item, Test, TestKind)
import Browser
import Browser.Events
import Dict exposing (Dict)
import Html exposing (Html, button, div, footer, h1, h2, h3, header, input, label, li, main_, p, section, span, strong, text, ul)
import Html.Attributes exposing (attribute, checked, class, classList, disabled, style, type_)
import Html.Events exposing (onCheck, onClick)
import Json.Decode as D
import Json.Encode as E
import Process
import Random
import Task


port playClip : E.Value -> Cmd msg


port stopAudio : () -> Cmd msg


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


type alias Model =
    { seed : Random.Seed
    , catalog : List Test
    , selected : List TestKind
    , session : Array Test
    , responses : Dict Int (List Response)
    , stoppedEarly : List Int
    , phase : Phase
    , clipCounter : Int
    , sounding : Maybe Int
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
    ( newSession (Random.initialSeed seed) Battery.allKinds, Cmd.none )


newSession : Random.Seed -> List TestKind -> Model
newSession seed0 selected =
    let
        ( catalog, seed ) =
            Random.step Battery.generateAll seed0
    in
    { seed = seed
    , catalog = catalog
    , selected = selected
    , session = Array.empty
    , responses = Dict.empty
    , stoppedEarly = []
    , phase = Intro
    , clipCounter = 0
    , sounding = Nothing
    }



-- UPDATE


type Msg
    = ToggleKind TestKind Bool
    | PlayReference
    | Begin
    | StartPractice Int
    | StartMain Int
    | PlayDue TrialKey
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
                    play 0 Audio.referenceTone model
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
                    , stoppedEarly = []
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
                    case ( trialKey t == key && t.stage == Ready, currentItem model t ) of
                        ( True, Just item ) ->
                            let
                                ( m, id, cmd ) =
                                    play item.answerFrom item.notes model
                            in
                            ( { m | phase = Trial { t | stage = Playing id } }, cmd )

                        _ ->
                            ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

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
            ( newSession model.seed model.selected, Cmd.none )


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
                    case currentItem model t |> Maybe.andThen (.choices >> choiceForKey key) of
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


play : Float -> List Audio.Note -> Model -> ( Model, Int, Cmd Msg )
play cue notes model =
    let
        id =
            model.clipCounter + 1
    in
    ( { model | clipCounter = id, sounding = Just id }, id, playClip (Audio.encodeClip id cue notes) )


startTrial : Int -> Bool -> Model -> ( Model, Cmd Msg )
startTrial test practice model =
    let
        trial =
            { test = test, practice = practice, position = 0, stage = Ready }
    in
    ( { model | phase = Trial trial }, schedule 900 trial )


schedule : Float -> TrialState -> Cmd Msg
schedule delay trial =
    Process.sleep delay |> Task.perform (\_ -> PlayDue (trialKey trial))


advance : TrialState -> Model -> ( Model, Cmd Msg )
advance t model =
    let
        next =
            { t | position = t.position + 1, stage = Ready }

        remaining =
            next.position < List.length (trialItems model t)

        giveUp =
            not t.practice && remaining && isGuessing (responsesFor t.test model)
    in
    if remaining && not giveUp then
        ( { model | phase = Trial next }, schedule 700 next )

    else if t.practice then
        ( { model | phase = PracticeDone t.test }, Cmd.none )

    else
        let
            m =
                pick giveUp { model | stoppedEarly = t.test :: model.stoppedEarly } model
        in
        if t.test + 1 < Array.length m.session then
            ( { m | phase = Briefing (t.test + 1) }, Cmd.none )

        else
            ( { m | phase = Results }, Cmd.none )


{-| Newest first.
-}
responsesFor : Int -> Model -> List Response
responsesFor test model =
    Dict.get test model.responses |> Maybe.withDefault []


guessWindow : Int
guessWindow =
    12


{-| True when the last `guessWindow` answers are no better than guessing would
give, plus one. Simulated on the pitch test, this shortens it a lot for
listeners who have reached their limit while moving the final score (with
skipped items credited at chance) by about one point in fifty.
-}
isGuessing : List Response -> Bool
isGuessing responses =
    let
        recent =
            List.take guessWindow responses
    in
    List.length recent
        == guessWindow
        && List.length (List.filter isCorrect recent)
        <= floor (chanceOf (List.map .item recent) + 1)


chanceOf : List Item -> Float
chanceOf items =
    items
        |> List.map (\item -> 1 / toFloat (max 1 (List.length item.choices)))
        |> List.sum


record : TrialState -> Int -> Model -> Model
record t answer model =
    case currentItem model t of
        Just item ->
            { model
                | responses =
                    Dict.update t.test
                        (\rs -> Just ({ item = item, answer = answer } :: Maybe.withDefault [] rs))
                        model.responses
            }

        Nothing ->
            model


trialItems : Model -> TrialState -> List Item
trialItems model t =
    case Array.get t.test model.session of
        Just test ->
            pick t.practice test.practice test.items

        Nothing ->
            []


currentItem : Model -> TrialState -> Maybe Item
currentItem model t =
    trialItems model t |> List.drop t.position |> List.head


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
        [ clipCue ClipCue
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
            withTest model test 0 (viewPracticeDone test)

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
        fraction =
            toFloat done / toFloat (max 1 (List.length currentTest.items))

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
                , span [ class "seg-name" ] [ text (Battery.info test.kind).name ]
                ]

        later =
            model.session |> Array.toList |> List.drop (current + 1)

        secondsLeft =
            itemSeconds (List.drop done currentTest.items)
                + itemSeconds (List.concatMap (\t -> t.practice ++ t.items) later)
    in
    div [ class "session" ]
        [ div [ class "session-head" ]
            [ span [] [ text (testHeading model current) ]
            , span [] [ text ("about " ++ String.fromInt (max 1 (round (secondsLeft / 60))) ++ " min left") ]
            ]
        , div [ class "segments" ] (List.indexedMap segment (Array.toList model.session))
        ]


itemSeconds : List Item -> Float
itemSeconds items =
    items
        |> List.map (\item -> Audio.clipLength item.notes + 2.5)
        |> List.sum


estimatedMinutes : List Test -> Int
estimatedMinutes tests =
    max 1 (round (itemSeconds (List.concatMap (\t -> t.practice ++ t.items) tests) / 60))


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
            [ h3 [] [ text "Before you begin" ]
            , ul [ class "rules" ]
                [ li [] [ text "Wear headphones and sit somewhere quiet." ]
                , li [] [ text "Play the reference tone and set your volume so it is clear but comfortable. Then leave the volume alone until you're done." ]
                , li [] [ text "Each item is played once. You can answer as soon as the second sound begins. If you are unsure, guess: there is no penalty." ]
                , li [] [ text "Each test gets harder as it goes. Once your answers are no better than guessing, it ends and moves on to the next one." ]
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
                [ text ("Begin · about " ++ String.fromInt (estimatedMinutes chosen) ++ " min") ]
            ]
        ]


viewTestOption : Model -> Test -> Html Msg
viewTestOption model test =
    let
        inf =
            Battery.info test.kind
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
            [ text (String.fromInt (List.length test.items) ++ " items · " ++ String.fromInt (estimatedMinutes [ test ]) ++ " min") ]
        ]


testHeading : Model -> Int -> String
testHeading model index =
    "Test " ++ String.fromInt (index + 1) ++ " of " ++ String.fromInt (Array.length model.session)


viewBriefing : Model -> Int -> Test -> Html Msg
viewBriefing model index test =
    let
        inf =
            Battery.info test.kind

        sample =
            List.head test.items |> Maybe.map .choices |> Maybe.withDefault []
    in
    div [ class "briefing" ]
        [ if List.member (index - 1) model.stoppedEarly then
            p [ class "notice" ]
                [ text "The previous test ended early: your last answers were no better than guessing, so its remaining, harder items were skipped and will be scored as guesses." ]

          else
            text ""
        , h2 [] [ text inf.name ]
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


viewPracticeDone : Int -> Test -> Html Msg
viewPracticeDone index test =
    let
        inf =
            Battery.info test.kind
    in
    div [ class "briefing" ]
        [ p [ class "eyebrow" ] [ text inf.name ]
        , h2 [] [ text "Practice complete" ]
        , p [] [ text ("The test has " ++ String.fromInt (List.length test.items) ++ " items. It starts easy and gets harder, and ends early if your answers become no better than guessing. You won't be told whether your answers are right until the end.") ]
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
            Battery.info test.kind

        items =
            pick t.practice test.practice test.items

        total =
            List.length items

        item =
            currentItem model t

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

        counter =
            pick t.practice "Practice " "Item "
                ++ String.fromInt (t.position + 1)
                ++ " of "
                ++ String.fromInt total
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
                    , strong [] [ text (String.fromInt (t.position + 1)) ]
                    ]
                ]
            ]
        , viewParts inf.part (activePart model t)
        , p [ classList [ ( "status", True ), ( "question", not (isPlaying t.stage) && t.stage /= Ready ) ], attribute "aria-live" "polite" ]
            [ text status ]
        , case item of
            Just it ->
                viewChoices t it

            Nothing ->
                text ""
        , case ( t.stage, item ) of
            ( Feedback answer, Just it ) ->
                viewFeedback answer it

            _ ->
                text ""
        , div [ class "trial-foot" ]
            [ button [ class "link", onClick EndSession ] [ text "End session and see results" ] ]
        ]


{-| Which half of the item is sounding: 1 until the comparison starts, then 2.
-}
activePart : Model -> TrialState -> Maybe Int
activePart model t =
    case t.stage of
        Playing _ ->
            Just 1

        Ready ->
            Nothing

        _ ->
            pick (model.sounding /= Nothing) (Just 2) Nothing


viewParts : String -> Maybe Int -> Html Msg
viewParts label active =
    div [ class "parts" ]
        (List.map
            (\n ->
                span [ classList [ ( "part", True ), ( "on", active == Just n ) ] ]
                    [ text (label ++ " " ++ String.fromInt n) ]
            )
            [ 1, 2 ]
        )


isPlaying : Stage -> Bool
isPlaying stage =
    case stage of
        Playing _ ->
            True

        _ ->
            False


viewChoices : TrialState -> Item -> Html Msg
viewChoices t item =
    let
        feedbackFor =
            case t.stage of
                Feedback a ->
                    Just a

                _ ->
                    Nothing
    in
    div [ classList [ ( "choices", True ), ( "numbers", List.length item.choices > 2 ) ] ]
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
        taken =
            model.session
                |> Array.toIndexedList
                |> List.filterMap
                    (\( i, test ) ->
                        Dict.get i model.responses
                            |> Maybe.map (\rs -> ( List.member i model.stoppedEarly, test, List.reverse rs ))
                    )
    in
    div [ class "results" ]
        [ p [ class "eyebrow" ] [ text "Results" ]
        , h2 [] [ text "Your profile" ]
        , if List.isEmpty taken then
            p [] [ text "No test items were answered." ]

          else
            div [] (List.map viewResultCard taken)
        , p [ class "caveat" ]
            [ text "Seashore's published norms are percentile ranks by school grade, measured with his phonograph recordings. These synthesized items are modeled on the 1939 revision but are not calibrated against those norms, so compare a score with chance and with your own later attempts rather than with the original tables." ]
        , div [ class "actions" ]
            [ button [ class "btn primary", onClick Restart ] [ text "Start over with new items" ] ]
        ]


{-| A test that stopped early because the listener was guessing has its
skipped items credited at chance, so its score stays comparable to a full run.
A session ended by hand is scored on the answered items only.
-}
viewResultCard : ( Bool, Test, List Response ) -> Html Msg
viewResultCard ( early, test, responses ) =
    let
        inf =
            Battery.info test.kind

        answered =
            List.length responses

        total =
            List.length test.items

        right =
            List.length (List.filter isCorrect responses)

        skipped =
            pick early (List.drop answered test.items) []

        credit =
            chanceOf skipped

        score =
            toFloat right + credit

        outOf =
            answered + List.length skipped

        chance =
            chanceOf (List.map .item responses ++ skipped)

        pct x =
            100 * x / toFloat (max 1 outOf)

        lastLevel =
            List.reverse responses |> List.head |> Maybe.map (.item >> .level) |> Maybe.withDefault ""

        note =
            if early then
                String.fromInt right
                    ++ " of "
                    ++ String.fromInt answered
                    ++ " right, stopping at "
                    ++ lastLevel
                    ++ " when your answers were no better than guessing. The "
                    ++ String.fromInt (List.length skipped)
                    ++ " skipped items count as guesses (+"
                    ++ oneDecimal credit
                    ++ "). Chance alone would give about "
                    ++ String.fromInt (round chance)
                    ++ "."

            else
                String.fromInt (round (pct (toFloat right)))
                    ++ "% correct; chance would give about "
                    ++ String.fromInt (round chance)
                    ++ "."
                    ++ pick (answered < total) (" Ended after " ++ String.fromInt answered ++ " of " ++ String.fromInt total ++ " items.") ""
    in
    section [ class "result-card" ]
        [ div [ class "result-head" ]
            [ h3 [] [ text inf.name ]
            , span [ class "score" ]
                [ strong [] [ text (pick early (oneDecimal score) (String.fromInt right)) ]
                , text (" / " ++ String.fromInt outOf)
                ]
            ]
        , div [ class "meter" ]
            [ div [ class "meter-fill", style "width" (String.fromFloat (pct score) ++ "%") ] []
            , div [ class "meter-chance", style "left" (String.fromFloat (pct chance) ++ "%") ] []
            ]
        , p [ class "result-note" ] [ text note ]
        , div [ class "breakdown" ] (List.map viewLevelRow (byLevel responses))
        ]


oneDecimal : Float -> String
oneDecimal x =
    String.fromFloat (toFloat (round (x * 10)) / 10)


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
