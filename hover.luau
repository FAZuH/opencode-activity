--!strict
-- Hover intent for the context card beside the list: the pointer must rest on a session card a
-- moment before its context shows, and leaving gives a moment's grace, so a pointer brushing a
-- card's edge or crossing a group title doesn't flash it. Once a card shows, the next card the
-- pointer reaches takes its place at once, and the pointer may move onto the context card to read
-- it. `step` takes an event and returns the effects to run; timers come back as events.

local hover = {}

-- Seconds the pointer rests on a card before its context shows, and the grace after it leaves.
hover.SHOW_DELAY = 0.35
hover.HIDE_DELAY = 0.18

export type State =
    { kind: "none" }
    | { kind: "pending", key: string, token: number }
    | { kind: "shown", key: string }
    | { kind: "leaving", key: string, token: number }

export type Event =
    { type: "entered", key: string }
    | { type: "left", key: string }
    | { type: "card.entered" }
    | { type: "card.left" }
    | { type: "timer", token: number }
    | { type: "reset" }

export type Effect = { type: "timer", seconds: number, token: number } | { type: "redraw" }

hover.initial = { kind = "none" } :: State

-- The card whose context shows, if any.
function hover.shown(state: State): string?
    if state.kind == "shown" or state.kind == "leaving" then
        return state.key
    end
    return nil
end

local issued = 0
local function timer(seconds: number): (number, Effect)
    issued += 1
    return issued, { type = "timer", seconds = seconds, token = issued }
end

function hover.step(state: State, event: Event): (State, { Effect })
    if event.type == "reset" then
        return hover.initial, if hover.shown(state) then { { type = "redraw" } } else {}
    end
    if state.kind == "none" then
        if event.type == "entered" then
            local token, effect = timer(hover.SHOW_DELAY)
            return { kind = "pending", key = event.key, token = token }, { effect }
        end
        return state, {}
    elseif state.kind == "pending" then
        if event.type == "entered" then
            local token, effect = timer(hover.SHOW_DELAY)
            return { kind = "pending", key = event.key, token = token }, { effect }
        elseif event.type == "left" and event.key == state.key then
            return hover.initial, {}
        elseif event.type == "timer" and event.token == state.token then
            return { kind = "shown", key = state.key }, { { type = "redraw" } }
        end
        return state, {}
    elseif state.kind == "shown" then
        if event.type == "entered" and event.key ~= state.key then
            return { kind = "shown", key = event.key }, { { type = "redraw" } }
        elseif (event.type == "left" and event.key == state.key) or event.type == "card.left" then
            local token, effect = timer(hover.HIDE_DELAY)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        end
        return state, {}
    else -- leaving
        if event.type == "entered" then
            return { kind = "shown", key = event.key }, if event.key ~= state.key then { { type = "redraw" } } else {}
        elseif event.type == "card.entered" then
            return { kind = "shown", key = state.key }, {}
        elseif event.type == "timer" and event.token == state.token then
            return hover.initial, { { type = "redraw" } }
        end
        return state, {}
    end
end

return hover