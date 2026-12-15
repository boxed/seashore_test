module Staircase exposing
    ( Estimate(..)
    , Rule
    , Scale(..)
    , Staircase
    , Trial
    , answer
    , estimate
    , finished
    , init
    , progress
    )

{-| A two-down, one-up adaptive staircase (Levitt, 1971): two right answers
in a row make the next item harder, one wrong answer makes it easier. The
level then hovers around the point where about 71% of answers are right, and
the threshold is the average of the levels at which the track turned around.

A single slip costs one step, which the following answers win back, so a
moment of inattention doesn't decide the result.

-}


type Scale
    = Shrinking -- harder is smaller; steps multiply or divide the level
    | Growing -- harder is larger; steps are added or subtracted


{-| `coarse` is the step until the track has turned twice, `fine` the step
after that. The run ends after `reversals` turns, of which the first
`discard` are left out of the estimate, or after `maxTrials` items.
-}
type alias Rule =
    { start : Float
    , easiest : Float
    , hardest : Float
    , coarse : Float
    , fine : Float
    , scale : Scale
    , reversals : Int
    , discard : Int
    , maxTrials : Int
    }


type Direction
    = Harder
    | Easier


type alias Trial =
    { level : Float
    , correct : Bool
    }


{-| `reversals` and `trials` are newest first.
-}
type alias Staircase =
    { level : Float
    , streak : Int
    , heading : Maybe Direction
    , reversals : List Float
    , trials : List Trial
    }


type Estimate
    = Measured Float
    | Better Float -- at or beyond the hardest level the test can present
    | Worse Float -- at or beyond the easiest level
    | Unsettled -- too few turns to say


init : Rule -> Staircase
init rule =
    { level = rule.start
    , streak = 0
    , heading = Nothing
    , reversals = []
    , trials = []
    }


answer : Rule -> Bool -> Staircase -> Staircase
answer rule correct s =
    let
        logged =
            { s | trials = { level = s.level, correct = correct } :: s.trials }
    in
    if not correct then
        move rule Easier logged

    else if s.streak >= 1 then
        move rule Harder logged

    else
        { logged | streak = s.streak + 1 }


move : Rule -> Direction -> Staircase -> Staircase
move rule direction s =
    let
        turned =
            s.heading /= Nothing && s.heading /= Just direction

        reversals =
            if turned then
                s.level :: s.reversals

            else
                s.reversals

        step =
            if List.length reversals < 2 then
                rule.coarse

            else
                rule.fine
    in
    { s
        | level = shift rule step direction s.level
        , streak = 0
        , heading = Just direction
        , reversals = reversals
    }


shift : Rule -> Float -> Direction -> Float -> Float
shift rule step direction level =
    case ( rule.scale, direction ) of
        ( Shrinking, Harder ) ->
            max rule.hardest (level / step)

        ( Shrinking, Easier ) ->
            min rule.easiest (level * step)

        ( Growing, Harder ) ->
            min rule.hardest (level + step)

        ( Growing, Easier ) ->
            max rule.easiest (level - step)


pinnedRun : Int
pinnedRun =
    6


{-| True after a run of right answers at the hardest level: the listener is
better than the test can measure, and more items would add nothing.
-}
pinned : Rule -> Staircase -> Bool
pinned rule s =
    let
        recent =
            List.take pinnedRun s.trials
    in
    List.length recent == pinnedRun && List.all (\t -> t.correct && t.level == rule.hardest) recent


finished : Rule -> Staircase -> Bool
finished rule s =
    List.length s.reversals >= rule.reversals || List.length s.trials >= rule.maxTrials || pinned rule s


progress : Rule -> Staircase -> Float
progress rule s =
    if finished rule s then
        1

    else
        max
            (toFloat (List.length s.reversals) / toFloat rule.reversals)
            (toFloat (List.length s.trials) / toFloat rule.maxTrials)


{-| The average of the turning points after the discarded ones, taken on a
log scale for a `Shrinking` rule. An even number is used, so that upper and
lower turns balance.
-}
estimate : Rule -> Staircase -> Estimate
estimate rule s =
    let
        usable =
            max 0 (List.length s.reversals - rule.discard)

        used =
            List.take (usable - modBy 2 usable) s.reversals

        half =
            case rule.scale of
                Shrinking ->
                    sqrt rule.fine

                Growing ->
                    rule.fine / 2

        closeTo bound value =
            case rule.scale of
                Shrinking ->
                    value <= bound * half && value >= bound / half

                Growing ->
                    abs (value - bound) <= half
    in
    if pinned rule s then
        Better rule.hardest

    else if List.length used < 2 then
        Unsettled

    else
        let
            value =
                mean rule.scale used
        in
        if closeTo rule.hardest value then
            Better rule.hardest

        else if closeTo rule.easiest value then
            Worse rule.easiest

        else
            Measured value


mean : Scale -> List Float -> Float
mean scale values =
    let
        n =
            toFloat (max 1 (List.length values))
    in
    case scale of
        Shrinking ->
            e ^ (List.sum (List.map (logBase e) values) / n)

        Growing ->
            List.sum values / n
