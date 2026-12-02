--!strict
-- The popover, in the app's dropdown look (`menu-v2`, `opencode-ui/src/popover`): a raised surface
-- with 6 pt corners 2 pt around its rows, 4 pt row highlights, group titles as its list headers
-- (12 pt, faint) on 28 pt rows, labels 12 pt in. Its groups are Blocked, Working and Recent, each row a
-- session card that a click opens in its tab: the title with the status mark at its end, then the
-- folder with the age, and for a blocked session what it waits for. The open session's card is
-- the accent. Under the list, a hairline and the filter; beside it, while the pointer rests on a
-- card, a card with the session's context.

local ui = require("@opencode/ui")
local model = require("./model")

export type Env = {
    I18n: I18nService,
    sections: model.Sections,
    -- The open session's id and its parent's, so a subagent's root reads as open too.
    routed: { [string]: boolean },
    now: number,
    expanded: boolean,
    limit: number,
    -- The filter's text, lowercased and trimmed.
    query: string,
    filter: Editor,
    -- The card whose context shows, `<server>:<id>`.
    hovered: string?,
    serverName: (serverId: string) -> string,
    open: (entry: model.Entry) -> (),
    hover: (entry: model.Entry, entered: boolean) -> (),
    -- The pointer entered or left the context card.
    hoverCard: (entered: boolean) -> (),
    -- A press beside the list, where no context card shows.
    dismiss: () -> (),
    toggleMore: () -> (),
}

-- `menu-v2`'s measures, and what the hover card's placement adds up.
local INSET = 2
local GROUP_H = 28
-- Above a group title that follows another group.
local GROUP_HEAD = 4
local CARD_H = 46
local MORE_H = 28
local LIST_MAX_H = 520
local WIDTH = 320
-- The context card's width, and the room the popover always keeps for it beside the list: the
-- popover never changes size as the card comes and goes, so nothing in it moves.
local HOVER_W = 280
local HOVER_GAP = 6
-- The filter row and the hairline over it.
local FOOT_H = 37
-- About how many characters of the callout's text fit on its line, and the most it shows.
local CALLOUT_CHARS = 44
local CALLOUT_MAX = 84

local SURFACE = table.freeze({
    key = "inbox-pill-card",
    w = WIDTH,
    radius = INSET + 4,
    fill = "surface-1",
    shadow = "floating",
    clip = true,
} :: UiBoxProps)
local LIST = table.freeze({
    key = "inbox-pill-list",
    direction = "col",
    role = "list",
    focusGroup = true,
    w = "full",
    pad = INSET,
    maxH = LIST_MAX_H,
    scrollY = true,
} :: UiFrameProps)
local GROUP = table.freeze({ w = "full", h = GROUP_H, pl = 12, pr = 6, gap = 6, align = "center" } :: UiBoxProps)
local GROUP_NEXT = table.freeze({ w = "full", h = GROUP_H + GROUP_HEAD, pt = GROUP_HEAD, pl = 12, pr = 6, gap = 6, align = "center" } :: UiBoxProps)
-- A group's title: Desktop's list header, 12 pt on 18, faint (`popover::HEADER`).
local GROUP_TEXT = table.freeze({ size = 12, lineHeight = 18, color = "text-faint", noWrap = true } :: UiTextProps)
local ALERT_DOT = table.freeze({ w = 6, h = 6, radius = 3, fill = "status-danger" } :: UiBoxProps)

local CARD = table.freeze({
    w = "full",
    pl = 12,
    pr = 10,
    py = 6,
    gap = 2,
    radius = 4,
    role = "button",
    hoverTransition = "instant",
} :: UiBoxProps)
local LINE1 = table.freeze({ w = "full", h = 16, gap = 8, align = "center" } :: UiBoxProps)
local LINE2 = table.freeze({ w = "full", h = 16, gap = 8, align = "center" } :: UiBoxProps)
local function textStyle(size: number, color: Color, weight: FontWeight?, opacity: number?): UiTextProps
    return table.freeze({
        size = size,
        lineHeight = 16,
        color = color,
        weight = weight or "regular",
        opacity = opacity,
        noWrap = true,
        truncate = true,
        grow = 1,
        shrink = true,
        minW = 0,
        dir = "auto",
    }) :: any
end
local TITLE = textStyle(13, "text-chrome", "medium")
local TITLE_ON = textStyle(13, "text-on-accent", "medium")
local LINE = textStyle(12, "text-weak")
local LINE_ON = textStyle(12, "text-on-accent", nil, 0.84)
local AGE = table.freeze({ size = 12, lineHeight = 16, color = "text-faint", tabular = true, noWrap = true } :: UiTextProps)
local AGE_ON = table.freeze({ size = 12, lineHeight = 16, color = "text-on-accent", opacity = 0.84, tabular = true, noWrap = true } :: UiTextProps)
local CALLOUT = table.freeze({ w = "full", mt = 4, px = 8, py = 6, gap = 1, radius = 4, fill = "surface-2" } :: UiBoxProps)
local CALLOUT_ON = table.freeze({ w = "full", mt = 4, px = 8, py = 6, gap = 1, radius = 4, fill = ui.hex("#FFFFFF24") } :: UiBoxProps)
local CALLOUT_HEAD = table.freeze({ size = 12, weight = "medium", lineHeight = 16, color = "text-chrome", noWrap = true, truncate = true } :: UiTextProps)
local CALLOUT_HEAD_ON = table.freeze({ size = 12, weight = "medium", lineHeight = 16, color = "text-on-accent", noWrap = true, truncate = true } :: UiTextProps)
local CALLOUT_TEXT = table.freeze({ size = 12, lineHeight = 16, color = "text-weak", wrap = true, w = "full" } :: UiTextProps)
local CALLOUT_TEXT_ON = table.freeze({ size = 12, lineHeight = 16, color = "text-on-accent", opacity = 0.84, wrap = true, w = "full" } :: UiTextProps)

local MORE = table.freeze({
    key = "inbox-pill-more",
    w = "full",
    h = MORE_H,
    pl = 12,
    align = "center",
    radius = 4,
    role = "button",
    hover = "surface-hover",
    press = "surface-press",
    hoverTransition = "instant",
} :: UiBoxProps)
local MORE_TEXT = table.freeze({ size = 13, lineHeight = 16, color = "text-weak", noWrap = true } :: UiTextProps)
local EMPTY = table.freeze({ w = "full", h = 56, center = true } :: UiBoxProps)
local EMPTY_TEXT = table.freeze({ size = 13, color = "text-faint" } :: UiTextProps)
-- The filter under the list, as the Search sessions dialog draws its search: an icon and a bare
-- field, a hairline between it and the list.
local SEARCH = table.freeze({ key = "inbox-pill-search", w = "full", h = 36, pl = 14, pr = 10, gap = 8, align = "center" } :: UiBoxProps)

local HOVER = table.freeze({
    key = "inbox-pill-hover",
    w = HOVER_W,
    px = 12,
    py = 10,
    gap = 2,
    radius = INSET + 4,
    fill = "surface-1",
    shadow = "floating",
} :: UiBoxProps)
local HOVER_HEAD = table.freeze({ w = "full", gap = 8, align = "start" } :: UiBoxProps)
local HOVER_TITLE = table.freeze({ size = 13, weight = "medium", lineHeight = 18, color = "text-chrome", wrap = true, grow = 1, shrink = true, minW = 0, dir = "auto" } :: UiTextProps)
local HOVER_PLACE = table.freeze({ size = 12, lineHeight = 16, color = "text-weak", noWrap = true, truncate = true } :: UiTextProps)
local HOVER_TEXT = table.freeze({ size = 12, lineHeight = 17, color = "text-weak", wrap = true, w = "full", mt = 8 } :: UiTextProps)
local HOVER_OPTS = table.freeze({ w = "full", gap = 2, mt = 6 } :: UiBoxProps)
local HOVER_OPT = table.freeze({ w = "full", px = 8, py = 4, radius = 4, fill = "surface-2" } :: UiBoxProps)
local HOVER_OPT_TEXT = table.freeze({ size = 12, lineHeight = 16, color = "text-chrome", wrap = true } :: UiTextProps)
local HOVER_DIR = table.freeze({ size = 11, lineHeight = 14, color = "text-faint", mono = true, mt = 8, noWrap = true, truncate = true } :: UiTextProps)
local BADGE = table.freeze({ px = 6, h = 18, radius = 4, fill = "surface-3", align = "center" } :: UiBoxProps)
local BADGE_TEXT = table.freeze({ size = 11, weight = "medium", lineHeight = 14, color = "text-chrome", noWrap = true } :: UiTextProps)

local M = {}

function M.key(e: model.Entry): string
    return `{e.session.serverId}:{e.session.id}`
end

-- "now" under a minute, then minutes, hours and days, as the built-in Inbox writes ages.
local function age(I18n: I18nService, ms: number): string
    local s = math.max(0, math.floor(ms / 1000))
    if s < 60 then
        return I18n:T("age.now")
    elseif s < 3600 then
        return I18n:T("age.minutes", { count = math.floor(s / 60) })
    elseif s < 86400 then
        return I18n:T("age.hours", { count = math.floor(s / 3600) })
    end
    return I18n:T("age.days", { count = math.floor(s / 86400) })
end

local function waits(e: model.Entry): boolean
    return e.status == "approval" or e.status == "input"
end

local function dot(size: number, fill: Color, opacity: number?): ui.Node
    return ui.box({ w = size, h = size, radius = size / 2, fill = fill, opacity = opacity })
end

-- The mark at the title's end: Rune's activity spinner while it works, else a dot.
local function mark(e: model.Entry, on: boolean): ui.Node?
    if e.status == "working" then
        return ui.icon("radar", { size = 14, color = if on then "icon-on-accent" else "icon-weak" })
    elseif e.status == "failed" then
        return dot(6, "status-danger")
    elseif e.status == "unread" then
        return dot(6, if on then "icon-on-accent" else "accent")
    elseif e.status == "idle" then
        return if on then dot(6, "icon-on-accent", 0.55) else dot(6, "border-strong")
    end
    return nil
end

local function line(env: Env, e: model.Entry): string
    local folder = model.folder(e.session.directory)
    if e.status == "failed" then
        return `{env.I18n:T("status.failed")} · {folder}`
    end
    return folder
end

local function clip(text: string, max: number): string
    local flat = string.gsub(text, "%s+", " ")
    local n = utf8.len(flat)
    if n and n > max then
        local cut = utf8.offset(flat, max) or (#flat + 1)
        return string.sub(flat, 1, cut - 1) .. "…"
    end
    return flat
end

-- The callout's text and about how many lines it takes.
local function calloutText(e: model.Entry): (string?, number)
    local blocked = e.blocked
    if blocked == nil or blocked.text == "" then
        return nil, 0
    end
    local text = clip(blocked.text, CALLOUT_MAX)
    return text, if (utf8.len(text) or #text) > CALLOUT_CHARS then 2 else 1
end

local function cardHeight(e: model.Entry): number
    if not waits(e) then
        return CARD_H
    end
    local _, lines = calloutText(e)
    return CARD_H + 4 + 6 + 16 + (if lines > 0 then 1 + lines * 16 else 0) + 6
end

local function card(v: View, env: Env, e: model.Entry): ui.Node
    local s = e.session
    local I18n = env.I18n
    local title = if s.title ~= "" then s.title else I18n:T("untitled")
    local on = env.routed[s.id] == true
    local head: { ui.Node } = { ui.text(title, if on then TITLE_ON else TITLE) }
    local m = mark(e, on)
    if m then
        table.insert(head, m)
    end
    local foot: { ui.Node } = { ui.text(line(env, e), if on then LINE_ON else LINE) }
    if e.status ~= "working" then
        table.insert(foot, ui.text(age(I18n, env.now - e.since), if on then AGE_ON else AGE))
    end
    local kids: { ui.Node } = { ui.row(LINE1, head), ui.row(LINE2, foot) }
    if waits(e) then
        local heading = I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer")
        local text = calloutText(e)
        local body: { ui.Node } = { ui.text(heading, if on then CALLOUT_HEAD_ON else CALLOUT_HEAD) }
        if text then
            table.insert(body, ui.text(text, if on then CALLOUT_TEXT_ON else CALLOUT_TEXT))
        end
        table.insert(kids, ui.col(if on then CALLOUT_ON else CALLOUT, body))
    end
    return ui.col(CARD, {
        key = `row-{M.key(e)}`,
        label = title,
        fill = if on then "accent" else nil,
        hover = if on then nil else "surface-hover",
        press = if on then nil else "surface-press",
        onPress = v:Handler(function()
            env.open(e)
        end),
        onHover = v:Handler(function(ev)
            env.hover(e, ev.entered == true)
        end),
    }, kids)
end

local function badge(I18n: I18nService, e: model.Entry): ui.Node
    local name = if waits(e) then "badge.blocked"
        elseif e.status == "working" then "badge.working"
        elseif e.status == "failed" then "badge.failed"
        elseif e.status == "unread" then "badge.unread"
        else "badge.done"
    return ui.row(BADGE, { ui.text(I18n:T(name), BADGE_TEXT) })
end

-- About how tall the context card draws, so it can stay inside the popover's height.
local function hovercardHeight(e: model.Entry): number
    local lines = function(text: string, chars: number): number
        return math.max(1, math.ceil((utf8.len(text) or #text) / chars))
    end
    local h = 10 + lines(e.session.title, 30) * 18 + 16 + 8 + 14 + 8 + 10
    local blocked = e.blocked
    if waits(e) and blocked then
        h += lines(blocked.text, 40) * 17
        for _, o in blocked.options do
            h += 2 + 8 + lines(o, 36) * 16
        end
        h += if #blocked.options > 0 then 6 else 0
    else
        h += 17
    end
    return h
end

local function hovercard(env: Env, e: model.Entry): ui.Node
    local I18n = env.I18n
    local s = e.session
    local title = if s.title ~= "" then s.title else I18n:T("untitled")
    local kids: { ui.Node } = {
        ui.row(HOVER_HEAD, { ui.text(title, HOVER_TITLE), badge(I18n, e) }),
        ui.text(I18n:T("hover.place", { folder = model.folder(s.directory), server = env.serverName(s.serverId) }), HOVER_PLACE),
    }
    local blocked = e.blocked
    if waits(e) then
        local heading = I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer")
        table.insert(kids, ui.text(if blocked and blocked.text ~= "" then blocked.text else heading, HOVER_TEXT))
        if blocked and #blocked.options > 0 then
            local opts: { ui.Node } = {}
            for _, o in blocked.options do
                table.insert(opts, ui.box(HOVER_OPT, { ui.text(o, HOVER_OPT_TEXT) }))
            end
            table.insert(kids, ui.col(HOVER_OPTS, opts))
        end
    else
        local secs = math.max(0, math.floor((env.now - e.since) / 1000))
        local name = if e.status == "working" then "hover.working"
            elseif e.status == "failed" then "hover.failed"
            elseif e.status == "unread" then "hover.unread"
            else "hover.done"
        local text = if secs < 60 then I18n:T(name .. ".now") else I18n:T(name, { time = age(I18n, env.now - e.since) })
        table.insert(kids, ui.text(text, HOVER_TEXT))
    end
    table.insert(kids, ui.text(model.short(s.directory), HOVER_DIR))
    return ui.col(HOVER, kids)
end

function M.render(v: View, env: Env): ui.Node
    local I18n = env.I18n
    local sec = env.sections
    local rows: { ui.Node } = {}
    -- How far down the list the next row's top sits.
    local y = INSET
    local hovered: model.Entry? = nil
    local hoveredTop = 0

    local function group(id: string, title: string, entries: { model.Entry }, total: number?, alert: boolean?)
        local shown: { model.Entry } = {}
        for _, e in entries do
            if model.matches(e, env.query) then
                table.insert(shown, e)
            end
        end
        if #shown == 0 then
            return
        end
        local first = #rows == 0
        local after = if alert then ui.box(ALERT_DOT) else ui.text(tostring(if env.query ~= "" then #shown else (total or #shown)), GROUP_TEXT)
        table.insert(rows, ui.row(if first then GROUP else GROUP_NEXT, { key = `group-{id}` }, { ui.text(title, GROUP_TEXT), after }))
        y += if first then GROUP_H else GROUP_H + GROUP_HEAD
        for _, e in shown do
            if env.hovered == M.key(e) then
                hovered = e
                hoveredTop = y
            end
            table.insert(rows, card(v, env, e))
            y += cardHeight(e)
        end
    end

    group("blocked", I18n:T("section.blocked"), sec.needs, nil, true)
    group("working", I18n:T("section.working"), sec.working)
    local recent = sec.recent
    if env.query == "" and not env.expanded and #recent > env.limit then
        local capped = {}
        for i = 1, env.limit do
            capped[i] = recent[i]
        end
        recent = capped
    end
    group("recent", I18n:T("section.recent"), recent, sec.recentTotal)
    if env.query == "" and sec.recentTotal > env.limit then
        table.insert(
            rows,
            ui.row(MORE, {
                label = I18n:T(if env.expanded then "less" else "more"),
                onPress = v:Handler(function()
                    env.toggleMore()
                end),
            }, { ui.text(I18n:T(if env.expanded then "less" else "more"), MORE_TEXT) })
        )
    end
    if #rows == 0 then
        table.insert(rows, ui.box(EMPTY, { ui.text(I18n:T(if env.query ~= "" then "empty.filter" else "empty"), EMPTY_TEXT) }))
    end

    local list = ui.col(SURFACE, { role = "group", label = I18n:T("inbox") }, {
        ui.frame(LIST, rows),
        ui.divider(),
        ui.row(SEARCH, {
            ui.icon("filter", { size = 16, color = "icon-weak" }),
            ui.field({
                key = "inbox-pill-filter",
                editor = env.filter,
                placeholder = I18n:T("filter"),
                variant = "bare",
                label = I18n:T("filter"),
                grow = 1,
            }),
        }),
    })
    -- The context card, pinned in the room kept beside the list: level with the card it tells about,
    -- kept inside the popover's height.
    local listH = math.min(y + INSET, LIST_MAX_H) + FOOT_H
    local h = hovered
    local slot: { ui.Node } = {}
    if h then
        local top = math.max(0, math.min(hoveredTop, listH - hovercardHeight(h)))
        table.insert(slot, ui.box({
            key = "inbox-pill-hover-pin",
            pin = { top = top, right = 0 },
            onHover = v:Handler(function(ev)
                env.hoverCard(ev.entered == true)
            end),
            onPress = v:Handler(function()
                env.open(h)
            end),
        }, { hovercard(env, h) }))
    end
    local beside = ui.box({
        key = "inbox-pill-hover-slot",
        w = HOVER_W,
        h = "full",
        onPress = v:Handler(function()
            env.dismiss()
        end),
    }, slot)
    return ui.row({ key = "inbox-pill-root", gap = HOVER_GAP, align = "start" }, { beside, list })
end

return M