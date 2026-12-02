--!strict
-- Hover intent for the reply card beside the list, which only a blocked session has. It shows the
-- moment the pointer comes onto a blocked row. While it shows, another row takes over only once
-- the pointer rests on it, `AIM` for another blocked row's card and `LINGER` for a row with none:
-- on the way from a row to its card (which can sit far below the row, level with its own top) the
-- pointer crosses other rows, and Rune's flyouts give way the same way (`AIM_TIMEOUT`; hover
-- events carry no position, so there's no safe triangle). A gap in the list (a group title) keeps
-- it as a row with none does; leaving the list keeps it for `CROSS`, the crossing onto the card. Once the pointer
-- reaches the card it is held: it stays, so a reply can be typed, until the pointer rests on
-- another row (a blocked row's card replaces it; any other row hides it), a reply is sent, or the
-- popover closes. `step` takes an event and returns the effects to run; timers come back as events.

local hover = {}

-- Seconds a card outlives its row once the pointer leaves it for nothing: enough to cross onto the
-- card, too short to see.
hover.CROSS = 0.1
-- Seconds the pointer rests on another blocked row before its card takes over from a shown one.
hover.AIM = 0.15
-- Seconds it rests on a row with no card before the shown card goes: longer, since a card's answer
-- field can sit far below its row, and the way there runs down the list past other rows.
hover.LINGER = 0.4

-- A row the pointer came onto while a card shows, which takes over when its timer fires.
export type Target = { key: string, blocked: boolean }

export type State =
    { kind: "none" }
    | { kind: "shown", key: string }
    | { kind: "leaving", key: string, token: number }
    | { kind: "aiming", key: string, target: Target, token: number, held: boolean }
    | { kind: "held", key: string }

export type Event =
    { type: "entered", key: string, blocked: boolean }
    -- `inList`: still over the list (a group title, a gap), not out of it.
    | { type: "left", key: string, inList: boolean }
    -- The pointer left the list: for the popover's edge, or onto the card.
    | { type: "list.left" }
    | { type: "card.entered" }
    | { type: "card.left" }
    | { type: "timer", token: number }
    | { type: "reset" }

export type Effect = { type: "timer", seconds: number, token: number } | { type: "redraw" }

hover.initial = { kind = "none" } :: State

-- The row whose card shows, if any.
function hover.shown(state: State): string?
    if state.kind == "none" then
        return nil
    end
    return state.key
end

-- The pointer reached the card: it stays while a reply is typed (an aim at another row included).
function hover.held(state: State): boolean
    return state.kind == "held" or (state.kind == "aiming" and state.held)
end

local issued = 0
local function timer(seconds: number): (number, Effect)
    issued += 1
    return issued, { type = "timer", seconds = seconds, token = issued }
end

local REDRAW: { Effect } = { { type = "redraw" } }

-- The pointer has rested on a row: its card if it's blocked, else none.
local function onto(state: State, key: string, blocked: boolean): (State, { Effect })
    local before = hover.shown(state)
    local after: State = if blocked then { kind = "shown", key = key } else hover.initial
    return after, if hover.shown(after) ~= before then REDRAW else {}
end

-- Another row while a card shows: it takes over if the pointer stays.
local function aim(key: string, target: Target, held: boolean): (State, { Effect })
    local token, effect = timer(if target.blocked then hover.AIM else hover.LINGER)
    return { kind = "aiming", key = key, target = target, token = token, held = held }, { effect }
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
    elseif state.kind == "shown" or state.kind == "leaving" then
        if event.type == "entered" then
            if event.key == state.key then
                return { kind = "shown", key = state.key }, {}
            end
            return aim(state.key, { key = event.key, blocked = event.blocked }, false)
        elseif event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        elseif state.kind == "shown" and ((event.type == "left" and event.key == state.key) or event.type == "card.left") then
            -- Over the list's gaps the card stays as over a row with none; out of the list, only for
            -- the crossing onto the card.
            local token, effect = timer(if event.type == "left" and event.inList then hover.LINGER else hover.CROSS)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        elseif state.kind == "leaving" and event.type == "list.left" then
            local token, effect = timer(hover.CROSS)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        elseif state.kind == "leaving" and event.type == "timer" and event.token == state.token then
            return hover.initial, REDRAW
        end
        return state, {}
    elseif state.kind == "aiming" then
        if event.type == "card.entered" then
            return { kind = "held", key = state.key }, {}
        elseif event.type == "entered" then
            if event.key == state.key then
                return { kind = if state.held then "held" else "shown", key = state.key } :: State, {}
            end
            return aim(state.key, { key = event.key, blocked = event.blocked }, state.held)
        elseif event.type == "left" and event.key == state.target.key then
            -- Off the crossed row, on toward the card (or out): the card stays as it was.
            if state.held then
                return { kind = "held", key = state.key }, {}
            end
            local token, effect = timer(if event.inList then hover.LINGER else hover.CROSS)
            return { kind = "leaving", key = state.key, token = token }, { effect }
        elseif event.type == "timer" and event.token == state.token then
            return onto(state, state.target.key, state.target.blocked)
        end
        return state, {}
    else -- held
        if event.type == "entered" and event.key ~= state.key then
            return aim(state.key, { key = event.key, blocked = event.blocked }, true)
        end
        return state, {}
    end
end

return hover
