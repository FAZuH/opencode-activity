--!strict
-- Hover intent for the reply card beside the list, which only a blocked session has, as Rune's
-- flyouts: it shows the moment the pointer comes onto a blocked row, the next blocked row takes its
-- place at once, and any other row hides it at once. Leaving a row for nothing (on the way to the
-- card, a 2 pt crossing) keeps it for `CROSS` only, which reads as instant. Once the pointer reaches
-- the card itself it is held: it stays, so a reply can be typed, until the pointer comes onto
-- another row (another blocked row's card replaces it; any other row hides it), a reply is sent, or
-- the popover closes. `step` takes an event and returns the effects to run; timers come back as events.

local hover = {}

-- Seconds a card outlives its row once the pointer leaves it for nothing: enough to cross onto the
-- card, too short to see.
hover.CROSS = 0.1

export type State =
    { kind: "none" }
    | { kind: "shown", key: string }
    | { kind: "leaving", key: string, token: number }
    | { kind: "held", key: string }

export type Event =
    { type: "entered", key: string, blocked: boolean }
    | { type: "left", key: string }
    | { type: "card.entered" }
    | { type: "card.left" }
    | { type: "timer", token: number }
    | { type: "reset" }

export type Effect = { type: "timer", seconds: number, token: number } | { type: "redraw" }

hover.initial = { kind = "none" } :: State

-- The row whose card shows, if any.
function hover.shown(state: State): string?
    if state.kind == "shown" or state.kind == "leaving" or state.kind == "held" then
        return state.key
    end
    return nil
end

local issued = 0
local function timer(seconds: number): (number, Effect)
    issued += 1
    return issued, { type = "timer", seconds = seconds, token = issued }
end

local REDRAW: { Effect } = { { type = "redraw" } }

-- The pointer came onto a row: its card if it's blocked, else none, at once.
local function onto(state: State, key: string, blocked: boolean): (State, { Effect })
    local before = hover.shown(state)
    local after: State = if blocked then { kind = "shown", key = key } else hover.initial
    return after, if hover.shown(after) ~= before then REDRAW else {}
end

function hover.step(state: State, event: Event): (State, { Effect })
    if event.type == "reset" then
        return hover.initial, if hover.shown(state) then REDRAW else {}
    end
    if state.kind == "none" then
        if event.type == "entered" and event.blocked then
            return onto(state, event.key, true)
        end
        return state, {}
    elseif state.kind == "shown" then
        if event.type == "entered" then
            return onto(state, event.key, event.blocked)
        elseif (event.type == "left" and event.key == state.key) or event.type == "card.left" then
            local token, effect = timer(hover.CROSS)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        elseif event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        end
        return state, {}
    elseif state.kind == "leaving" then
        if event.type == "entered" then
            return onto(state, event.key, event.blocked)
        elseif event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        elseif event.type == "timer" and event.token == state.token then
            return hover.initial, REDRAW
        end
        return state, {}
    else -- held
        if event.type == "entered" and event.key ~= state.key then
            return onto(state, event.key, event.blocked)
        end
        return state, {}
    end
end

return hover
