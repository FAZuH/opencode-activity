--!strict
-- Hover intent for the reply card beside the list, which only a blocked session has: the pointer
-- must rest on its row a moment before the card shows, and leaving gives a moment's grace, so a
-- pointer brushing a row's edge or crossing a group title doesn't flash it. Once a card shows,
-- the next blocked row the pointer reaches takes its place at once. Once the pointer reaches the
-- card itself it is held: it stays, so a reply can be typed, until the pointer rests on another
-- row (another blocked row's card replaces it; any other row hides it), a reply is sent, or the
-- popover closes. `step` takes an event and returns the effects to run; timers come back as events.

local hover = {}

-- Seconds the pointer rests on a row before its card shows (or replaces a held one), and the
-- grace after it leaves.
hover.SHOW_DELAY = 0.35
hover.HIDE_DELAY = 0.18

-- A row the pointer rests on while a card is held, which takes over when its timer fires.
export type Next = { row: string, blocked: boolean, token: number }

export type State =
    { kind: "none" }
    | { kind: "pending", key: string, token: number }
    | { kind: "shown", key: string }
    | { kind: "leaving", key: string, token: number }
    | { kind: "held", key: string, next: Next? }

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

function hover.step(state: State, event: Event): (State, { Effect })
    if event.type == "reset" then
        return hover.initial, if hover.shown(state) then REDRAW else {}
    end
    if state.kind == "none" then
        if event.type == "entered" and event.blocked then
            local token, effect = timer(hover.SHOW_DELAY)
            return { kind = "pending", key = event.key, token = token }, { effect }
        end
        return state, {}
    elseif state.kind == "pending" then
        if event.type == "entered" then
            if not event.blocked then
                return hover.initial, {}
            end
            local token, effect = timer(hover.SHOW_DELAY)
            return { kind = "pending", key = event.key, token = token }, { effect }
        elseif event.type == "left" and event.key == state.key then
            return hover.initial, {}
        elseif event.type == "timer" and event.token == state.token then
            return { kind = "shown", key = state.key }, REDRAW
        end
        return state, {}
    elseif state.kind == "shown" then
        if event.type == "entered" and event.blocked and event.key ~= state.key then
            return { kind = "shown", key = event.key }, REDRAW
        elseif (event.type == "entered" and not event.blocked) or (event.type == "left" and event.key == state.key) or event.type == "card.left" then
            local token, effect = timer(hover.HIDE_DELAY)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        elseif event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        end
        return state, {}
    elseif state.kind == "leaving" then
        if event.type == "entered" and event.blocked then
            return { kind = "shown", key = event.key }, if event.key ~= state.key then REDRAW else {}
        elseif event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        elseif event.type == "timer" and event.token == state.token then
            return hover.initial, REDRAW
        end
        return state, {}
    else -- held
        local next = state.next
        if event.type == "entered" then
            if event.key == state.key then
                return { kind = "held", key = state.key }, {}
            end
            local token, effect = timer(hover.SHOW_DELAY)
            return { kind = "held", key = state.key, next = { row = event.key, blocked = event.blocked, token = token } }, { effect }
        elseif (event.type == "left" and next and event.key == next.row) or event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        elseif event.type == "timer" and next and event.token == next.token then
            if next.blocked then
                return { kind = "shown", key = next.row }, REDRAW
            end
            return hover.initial, REDRAW
        end
        return state, {}
    end
end

return hover